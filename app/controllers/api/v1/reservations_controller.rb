module Api
  module V1
    class ReservationsController < BaseController
      def index
        return unless require_customer_scope!("reservations:read")

        response.headers["Cache-Control"] = "no-store"
        result =
          Reservations::Dispatch.call(
            operation: :index,
            principal: current_customer_principal,
            attributes: index_attributes
          )
        reservations = result.reservations
        total_pages = (result.total_count.to_f / reservations.limit_value).ceil

        render json: {
                 data: reservations.map { |reservation| reservation_payload(reservation) },
                 meta: {
                   count: reservations.size,
                   total_count: result.total_count,
                   page: reservations.current_page,
                   per_page: reservations.limit_value,
                   total_pages:,
                   next_page: reservations.next_page,
                   previous_page: reservations.prev_page,
                   venues: result.venues,
                   api_version: "v1"
                 }
               }
      end

      def show
        return unless require_customer_scope!("reservations:read")

        reservation =
          Reservations::Dispatch.call(
            operation: :show,
            principal: current_customer_principal,
            attributes: {
              id: params[:id]
            }
          )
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
        result =
          Reservations::Dispatch.call(operation: :create, principal:, attributes: create_attributes)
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

        Reservations::Dispatch.call(
          operation: :cancel,
          principal: current_reservation_principal,
          attributes: {
            reservation:
          }
        )
        response.headers["Cache-Control"] = "no-store"
        render json: { id: reservation.id, status: reservation.status }
      rescue ActiveRecord::RecordNotFound
        render_error("Reservation not found", :not_found)
      end

      private

      def portal_guest_capability
        Guest.resolve(request.headers["X-Seatwise-Guest-Token"])
      end

      def current_customer_principal
        Principals::Resolver.call(customer: current_customer)
      end

      def current_reservation_principal
        Principals::Resolver.call(
          customer: current_customer,
          guest: current_customer ? nil : current_guest
        )
      end

      def index_attributes
        params.to_unsafe_h.slice("page", "status", "venue_id", "q").symbolize_keys
      end

      def create_attributes
        allowed = %w[event_id quantity row_id seat_start seat_end email customer_id]
        params
          .to_unsafe_h
          .slice(*allowed)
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
