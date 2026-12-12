require "test_helper"

class Reservations::DispatchTest < ActiveSupport::TestCase
  test "rejects a missing principal before dispatch" do
    assert_raises(Reservations::Dispatch::MissingPrincipal) do
      Reservations::Dispatch.call(operation: :create, principal: nil, attributes: {})
    end
  end

  test "dispatches customer and guest principals to the customer service" do
    customer = customers(:one)
    guest = Guest.new(id: 50)
    attributes = { event_id: events(:one).id, email: "guest@example.com", quantity: 0 }

    customer_result =
      Reservations::Dispatch.call(
        operation: :create,
        principal: Principals::Resolver.call(customer:),
        attributes:
      )
    assert_equal "Reservation customer does not match the authenticated customer",
                 customer_result.error

    guest_result =
      Reservations::Dispatch.call(
        operation: :create,
        principal: Principals::Resolver.call(guest:),
        attributes:
      )
    assert_equal "quantity must be an integer from 1 to 6", guest_result.error
  end

  test "dispatches staff principals to the unimplemented staff service" do
    principal = Principals::Resolver.call(staff: Object.new)
    assert_raises(Reservations::Staff::Create::NotImplemented) do
      Reservations::Dispatch.call(operation: :create, principal:, attributes: {})
    end
  end

  test "rejects a principal type without a reservation operation" do
    principal = Principals::Resolver.call(admin: Object.new)

    assert_raises(Reservations::Dispatch::UnsupportedPrincipal) do
      Reservations::Dispatch.call(operation: :create, principal:, attributes: {})
    end
  end
end
