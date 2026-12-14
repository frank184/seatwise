module Reservations
  module Staff
    class Create
      class NotImplemented < StandardError
      end

      def self.call(operation:, principal:, attributes:)
        raise NotImplemented, "Staff reservation #{operation} is not implemented"
      end
    end
  end
end
