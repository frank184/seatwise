module Reservations
  module Customer
    class Show
      def self.call(principal:, attributes:)
        unless principal.type == :customer
          raise ArgumentError, "A customer principal is required for this operation"
        end

        principal.identity.reservations.find(attributes.fetch(:id))
      end
    end
  end
end
