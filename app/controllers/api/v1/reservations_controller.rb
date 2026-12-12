module Api
  module V1
    class ReservationsController < BaseController
      PER_PAGE = 10

      def index
        return unless require_customer_scope!("reservations:read")

        response.headers["Cache-Control"] = "no-store"
        expire_due_holds
        reservations = current_customer.reservations.includes(event: :venue)
        reservations = filter_reservations(reservations)
        total_count = reservations.count
        total_pages = (total_count.to_f / PER_PAGE).ceil
        requested_page = params[:page].to_s.to_i
        page = [[requested_page, 1].max, [total_pages, 1].max].min
        reservations = reservations.order(created_at: :desc, id: :desc).page(page).per(PER_PAGE)

        render json: {
                 data: reservations.map { |reservation| reservation_payload(reservation) },
                 meta: {
                   count: reservations.size,
                   total_count:,
                   page: reservations.current_page,
                   per_page: reservations.limit_value,
                   total_pages:,
                   next_page: reservations.next_page,
                   previous_page: reservations.prev_page,
                   venues: reservation_venues,
                   api_version: "v1"
                 }
               }
      end

      def show
        return unless require_customer_scope!("reservations:read")

        reservation = current_customer.reservations.find(params[:id])
        response.headers["Cache-Control"] = "no-store"
        render json: reservation_payload(reservation)
      rescue ActiveRecord::RecordNotFound
        render_error("Reservation not found", :not_found)
      end

      def create
        if bearer_request?
          return unless require_customer_scope!("reservations:manage")
        end
        return unless require_guest_or_customer!
        principal =
          Principals::Resolver.call(
            customer: current_customer,
            guest: current_customer ? nil : current_guest
          )
        result = ReservationService::Create.call(principal:, attributes: create_attributes)
        return render_error(result.error, result.error_status) unless result.success?

        response.headers["Cache-Control"] = "no-store"
        render json: reservation_payload(result.reservation), status: result.status
      end

      def destroy
        if bearer_request?
          return unless require_customer_scope!("reservations:manage")
        else
          return unless require_guest_or_customer!
        end

        reservation = find_reservation_for_current_customer(params[:id])
        return unless authorize_guest_reservation(reservation)
        unless reservation_policy(reservation).cancel?
          return render_error("Only active holds can be cancelled", :conflict)
        end

        reservation.with_lock { reservation.update!(status: :cancelled) if reservation.held? }
        response.headers["Cache-Control"] = "no-store"
        render json: { id: reservation.id, status: reservation.status }
      rescue ActiveRecord::RecordNotFound
        render_error("Reservation not found", :not_found)
      end

      private

      def portal_guest_capability
        Guest.resolve(request.headers["X-Seatwise-Guest-Token"])
      end

      def filter_reservations(reservations)
        case params[:status]
        when "active"
          reservations = reservations.where(status: %i[held confirmed])
        when "history"
          reservations = reservations.where(status: %i[expired cancelled])
        when "held", "confirmed", "cancelled", "expired"
          reservations = reservations.where(status: params[:status])
        end

        if params[:venue_id].present?
          venue_id = Integer(params[:venue_id], 10)
          reservations = reservations.joins(event: :venue).where(venues: { id: venue_id })
        end

        query = params[:q].to_s.strip
        return reservations if query.blank?

        pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
        reservations.joins(event: :venue).where(
          "CAST(reservations.id AS TEXT) ILIKE :query OR events.name ILIKE :query OR venues.name ILIKE :query",
          query: pattern
        )
      rescue ArgumentError
        reservations.none
      end

      def expire_due_holds
        current_customer
          .reservations
          .where(status: :held)
          .where("hold_expires_at <= ?", Time.current)
          .find_each { |reservation| Reservations::ExpireIfDue.call(reservation:) }
      end

      def reservation_venues
        current_customer
          .reservations
          .joins(event: :venue)
          .distinct
          .order("venues.name")
          .pluck("venues.id", "venues.name")
          .map { |id, name| { id:, name: } }
      end

      def create_attributes
        params
          .permit(:event_id, :quantity, :row_id, :seat_start, :seat_end, :email, :customer_id)
          .to_h
          .symbolize_keys
          .merge(
            idempotency_key: request.headers["Idempotency-Key"],
            guest_capability: current_customer ? portal_guest_capability : nil
          )
      end

      def reservation_payload(reservation)
        {
          id: reservation.id,
          event_id: reservation.event_id,
          event: {
            id: reservation.event.id,
            name: reservation.event.name,
            starts_at: reservation.event.start_time.iso8601,
            ends_at: reservation.event.end_time.iso8601,
            venue: {
              name: reservation.event.venue.name
            }
          },
          row_id: reservation.row_id,
          seat_start: reservation.seat_range.begin,
          seat_end: reservation.seat_range.end - 1,
          status: reservation.status,
          expires_at: reservation.hold_expires_at&.iso8601
        }
      end

      def render_error(message, status)
        render json: { error: { code: status.to_s, message: message } }, status: status
      end
    end
  end
end
