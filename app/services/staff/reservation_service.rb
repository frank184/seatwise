module Staff
  class ReservationService
    class NotImplemented < StandardError
    end

    def self.call(operation:, principal:, attributes:)
      raise NotImplemented, "Staff reservation #{operation} is not implemented"
    end
  end
end
