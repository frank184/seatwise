module Reservations
  module Customer
    class Cancel
      def self.call(principal:, attributes:)
        reservation = attributes.fetch(:reservation)
        unless owns_reservation?(principal, reservation)
          raise ArgumentError, "The principal must own the reservation"
        end

        reservation.with_lock { reservation.update!(status: :cancelled) if reservation.held? }
        reservation
      end

      def self.owns_reservation?(principal, reservation)
        case principal.type
        when :customer
          reservation.customer_id == principal.identity.id
        when :guest
          reservation.guest_id == principal.identity.id
        else
          false
        end
      end
      private_class_method :owns_reservation?
    end
  end
end
