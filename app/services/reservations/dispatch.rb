module Reservations
  class Dispatch
    class MissingPrincipal < StandardError
    end

    class UnsupportedPrincipal < StandardError
    end

    OPERATIONS = %i[create index show cancel].freeze

    def self.call(operation:, principal:, attributes:)
      raise MissingPrincipal, "A principal is required for reservation operations" unless principal

      service = service_for(operation, principal.type)
      if principal.type == :staff
        service.call(operation:, principal:, attributes:)
      else
        service.call(principal:, attributes:)
      end
    end

    def self.service_for(operation, actor_type)
      unless OPERATIONS.include?(operation)
        raise ArgumentError, "Unsupported reservation operation: #{operation}"
      end

      case [actor_type, operation]
      when %i[customer create], %i[guest create]
        Reservations::Customer::Create
      when %i[customer index]
        Reservations::Customer::Index
      when %i[customer show]
        Reservations::Customer::Show
      when %i[customer cancel], %i[guest cancel]
        Reservations::Customer::Cancel
      when %i[staff create]
        Reservations::Staff::Create
      when %i[staff index], %i[staff show], %i[staff cancel]
        Reservations::Staff::Create
      else
        raise UnsupportedPrincipal, "Reservation #{operation} is not supported for #{actor_type}"
      end
    end
    private_class_method :service_for
  end
end
