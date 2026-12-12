module ReservationService
  class Create
    def self.call(principal:, attributes:)
      raise MissingPrincipal, "A principal is required to create a reservation" unless principal

      case principal.type
      when :customer, :guest
        Customer::ReservationService.call(operation: :create, principal:, attributes:)
      when :staff
        Staff::ReservationService.call(operation: :create, principal:, attributes:)
      else
        raise UnsupportedPrincipal, "Reservation creation is not supported for #{principal.type}"
      end
    end
  end
end
