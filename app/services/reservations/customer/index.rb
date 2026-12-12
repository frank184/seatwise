module Reservations
  module Customer
    class Index
      PER_PAGE = 10
      Result = Data.define(:reservations, :total_count, :venues)

      def self.call(principal:, attributes:)
        customer = customer_for(principal)
        new(customer:, attributes:).call
      end

      def initialize(customer:, attributes:)
        @customer = customer
        @attributes = attributes.symbolize_keys
      end

      def call
        expire_due_holds
        relation = filter_reservations(customer.reservations.includes(event: :venue))
        total_count = relation.count
        total_pages = (total_count.to_f / PER_PAGE).ceil
        requested_page = attributes[:page].to_s.to_i
        page = [[requested_page, 1].max, [total_pages, 1].max].min
        Result.new(
          reservations: relation.order(created_at: :desc, id: :desc).page(page).per(PER_PAGE),
          total_count:,
          venues: reservation_venues
        )
      end

      private

      attr_reader :customer, :attributes

      def self.customer_for(principal)
        unless principal.type == :customer
          raise ArgumentError, "A customer principal is required for this operation"
        end

        principal.identity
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

      def expire_due_holds
        customer
          .reservations
          .where(status: :held)
          .where("hold_expires_at <= ?", Time.current)
          .find_each { |reservation| Reservations::ExpireIfDue.call(reservation:) }
      end

      def reservation_venues
        customer
          .reservations
          .joins(event: :venue)
          .distinct
          .order("venues.name")
          .pluck("venues.id", "venues.name")
          .map { |id, name| { id:, name: } }
      end
    end
  end
end
