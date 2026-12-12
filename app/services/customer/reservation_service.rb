require "digest"
require "set"

class Customer::ReservationService
  HOLD_DURATION = 5.minutes
  MAX_QUANTITY = 6
  PER_PAGE = 10
  Result =
    Data.define(:reservation, :status, :error, :error_status) do
      def success?
        error.nil?
      end
    end
  IndexResult = Data.define(:reservations, :total_count, :venues)

  def self.call(operation:, principal:, attributes:)
    service = new(principal:, attributes:)
    case operation
    when :create
      service.create
    when :index
      service.index
    when :show
      service.show
    when :cancel
      service.cancel
    else
      raise ArgumentError, "Unsupported customer reservation operation: #{operation}"
    end
  end

  def initialize(principal:, attributes:)
    @principal = principal
    @attributes = attributes.symbolize_keys
  end

  def create
    customer = principal.type == :customer ? principal.identity : nil
    guest = principal.type == :guest ? principal.identity : attributes[:guest_capability]
    event_id = attributes[:event_id]
    quantity = attributes[:quantity]
    submitted_email = attributes[:email].to_s.strip.downcase
    email = customer ? customer.email : submitted_email
    idempotency_key = attributes[:idempotency_key].to_s.strip
    coordinates_provided = %i[row_id seat_start seat_end].any? { |key| attributes.key?(key) }

    if customer &&
         (
           (submitted_email.present? && submitted_email != customer.email) ||
             (
               attributes[:customer_id].present? &&
                 attributes[:customer_id].to_s != customer.id.to_s
             )
         )
      return invalid_customer
    end
    unless event_id.is_a?(Integer) ? event_id.positive? : event_id.to_s.match?(/\A[1-9]\d*\z/)
      return failure("event_id must be a positive integer", :unprocessable_entity)
    end
    unless email.match?(/\A[^@\s]+@[^@\s]+\.[^@\s]+\z/)
      return failure("a valid email is required", :unprocessable_entity)
    end
    unless quantity.is_a?(Integer) && quantity.between?(1, MAX_QUANTITY)
      return failure("quantity must be an integer from 1 to 6", :unprocessable_entity)
    end
    if coordinates_provided
      coordinates = [attributes[:row_id], attributes[:seat_start], attributes[:seat_end]]
      unless coordinates.all? { |value| value.is_a?(Integer) && value.positive? }
        return invalid_coordinates
      end
      unless attributes[:seat_end] >= attributes[:seat_start] &&
               attributes[:seat_end] - attributes[:seat_start] + 1 == quantity
        return failure("seat range must match quantity", :unprocessable_entity)
      end
    end
    return failure("Idempotency-Key is required", :bad_request) if idempotency_key.blank?
    return failure("Idempotency-Key is too long", :bad_request) if idempotency_key.length > 255

    event = Event.find(event_id)
    selected_row = selected_row_for(event, coordinates_provided)
    if coordinates_provided &&
         (!selected_row || attributes[:seat_end] > selected_row.fetch("seat_count", 0).to_i)
      return failure("The selected row or seats do not exist", :unprocessable_entity)
    end

    fingerprint = request_fingerprint(event, quantity, email, guest, customer, coordinates_provided)
    reservation, replay, conflict =
      create_or_replay(
        event,
        customer,
        guest,
        email,
        quantity,
        idempotency_key,
        fingerprint,
        selected_row,
        coordinates_provided
      )
    return failure(conflict, :conflict) if conflict

    schedule_expiration(reservation) if reservation.held? && !replay
    Result.new(reservation:, status: replay ? :ok : :created, error: nil, error_status: nil)
  rescue ActiveRecord::RecordNotFound
    failure("Event not found", :not_found)
  rescue ActiveRecord::RecordNotUnique
    failure(
      "Reservation request could not be replayed safely; retry with the same Idempotency-Key",
      :conflict
    )
  rescue ActiveRecord::StatementInvalid => error
    raise unless error.cause.is_a?(PG::ExclusionViolation)

    failure("Those seats were just claimed; retry with a new Idempotency-Key", :conflict)
  end

  def index
    customer = customer_principal!
    expire_due_holds(customer)
    reservations = filter_reservations(customer.reservations.includes(event: :venue))
    total_count = reservations.count
    total_pages = (total_count.to_f / PER_PAGE).ceil
    requested_page = attributes[:page].to_s.to_i
    page = [[requested_page, 1].max, [total_pages, 1].max].min
    IndexResult.new(
      reservations: reservations.order(created_at: :desc, id: :desc).page(page).per(PER_PAGE),
      total_count:,
      venues: reservation_venues(customer)
    )
  end

  def show
    customer_principal!.reservations.find(attributes[:id])
  end

  def cancel
    reservation = attributes.fetch(:reservation)
    unless principal_owns_reservation?(reservation)
      raise ArgumentError, "The principal must own the reservation"
    end

    reservation.with_lock { reservation.update!(status: :cancelled) if reservation.held? }
    reservation
  end

  private

  attr_reader :principal, :attributes

  def customer_principal!
    unless principal.type == :customer
      raise ArgumentError, "A customer principal is required for this operation"
    end

    principal.identity
  end

  def invalid_customer
    failure("Reservation customer does not match the authenticated customer", :unprocessable_entity)
  end

  def invalid_coordinates
    failure("row_id, seat_start, and seat_end must be positive integers", :unprocessable_entity)
  end

  def principal_owns_reservation?(reservation)
    return false unless principal

    case principal.type
    when :customer
      reservation.customer_id == principal.identity.id
    when :guest
      reservation.guest_id == principal.identity.id
    else
      false
    end
  end

  def filter_reservations(reservations)
    case attributes[:status]
    when "active"
      reservations = reservations.where(status: %i[held confirmed])
    when "history"
      reservations = reservations.where(status: %i[expired cancelled])
    when "held", "confirmed", "cancelled", "expired"
      reservations = reservations.where(status: attributes[:status])
    end

    if attributes[:venue_id].present?
      venue_id = Integer(attributes[:venue_id], 10)
      reservations = reservations.joins(event: :venue).where(venues: { id: venue_id })
    end

    query = attributes[:q].to_s.strip
    return reservations if query.blank?

    pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    reservations.joins(event: :venue).where(
      "CAST(reservations.id AS TEXT) ILIKE :query OR events.name ILIKE :query OR venues.name ILIKE :query",
      query: pattern
    )
  rescue ArgumentError
    reservations.none
  end

  def expire_due_holds(customer)
    customer
      .reservations
      .where(status: :held)
      .where("hold_expires_at <= ?", Time.current)
      .find_each { |reservation| Reservations::ExpireIfDue.call(reservation:) }
  end

  def reservation_venues(customer)
    customer
      .reservations
      .joins(event: :venue)
      .distinct
      .order("venues.name")
      .pluck("venues.id", "venues.name")
      .map { |id, name| { id:, name: } }
  end

  def selected_row_for(event, coordinates_provided)
    return unless coordinates_provided

    event.rows.find { |row| row.fetch("row_id").to_i == attributes[:row_id] }
  end

  def request_fingerprint(event, quantity, email, guest, customer, coordinates_provided)
    actor_fingerprint = guest.present? ? "guest:#{guest.id}" : "customer:#{customer.id}"
    request_details = [event.id, quantity, email, actor_fingerprint]
    if coordinates_provided
      request_details.concat([attributes[:row_id], attributes[:seat_start], attributes[:seat_end]])
    end
    Digest::SHA256.hexdigest(request_details.join("\0"))
  end

  def create_or_replay(
    event,
    customer,
    guest,
    email,
    quantity,
    idempotency_key,
    fingerprint,
    selected_row,
    coordinates_provided
  )
    reservation = nil
    replay = false
    conflict = nil
    event.with_lock do
      reservation = event.reservations.find_by(idempotency_key:)
      if reservation
        replay = reservation.request_fingerprint == fingerprint
        conflict = "Idempotency-Key was already used with different booking details" unless replay
      else
        now = Time.current
        event
          .reservations
          .where(status: :held)
          .where("hold_expires_at <= ?", now)
          .update_all(status: Reservation.statuses.fetch("expired"), updated_at: now)
        allocation = allocation_for(event, quantity, selected_row, coordinates_provided)
        if allocation&.first
          row, first_seat = allocation
          customer ||= Customer.find_or_create_by!(email:)
          reservation =
            event.reservations.create!(
              customer:,
              guest:,
              row_id: row.fetch("row_id").to_i,
              seat_range: first_seat...(first_seat + quantity),
              status: :held,
              hold_expires_at: now + HOLD_DURATION,
              idempotency_key:,
              request_fingerprint: fingerprint
            )
        elsif conflict.nil?
          conflict =
            (
              if coordinates_provided
                "Those seats are no longer available"
              else
                "No adjacent seats are available"
              end
            )
        end
      end
    end
    [reservation, replay, conflict]
  end

  def allocation_for(event, quantity, selected_row, coordinates_provided)
    if coordinates_provided
      blocked =
        event
          .reservations
          .active_for_inventory
          .where(row_id: attributes[:row_id])
          .flat_map { |active_reservation| active_reservation.seat_range.to_a }
          .to_set
      requested = (attributes[:seat_start]..attributes[:seat_end]).to_a
      return nil, nil if requested.any? { |seat| blocked.include?(seat) }

      return selected_row, attributes[:seat_start]
    end

    blocked_by_row =
      event
        .reservations
        .active_for_inventory
        .group_by(&:row_id)
        .transform_values do |reservations|
          reservations.flat_map { |reservation| reservation.seat_range.to_a }.to_set
        end
    event
      .rows
      .sort_by { |row| row.fetch("allocation_order", 0).to_i }
      .each do |row|
        capacity = row.fetch("seat_count", 0).to_i
        blocked = blocked_by_row.fetch(row.fetch("row_id").to_i, Set.new)
        (1..(capacity - quantity + 1)).each do |first_seat|
          if (first_seat...(first_seat + quantity)).none? { |seat| blocked.include?(seat) }
            return row, first_seat
          end
        end
      end
    [nil, nil]
  end

  def schedule_expiration(reservation)
    ExpireReservationJob.set(wait_until: reservation.hold_expires_at).perform_later(reservation.id)
  rescue StandardError => error
    Rails.logger.error("Could not enqueue expiry for reservation #{reservation.id}: #{error.class}")
  end

  def failure(message, status)
    Result.new(reservation: nil, status: nil, error: message, error_status: status)
  end
end
