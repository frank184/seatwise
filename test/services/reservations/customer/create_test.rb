require "test_helper"

class Reservations::Customer::CreateTest < ActiveSupport::TestCase
  test "requires a valid customer email and quantity before querying inventory" do
    principal = Principals::Resolver.call(customer: customers(:one))

    result =
      Reservations::Customer::Create.call(
        principal:,
        attributes: {
          event_id: events(:one).id,
          email: "wrong@example.com",
          quantity: 0
        }
      )

    assert_equal "Reservation customer does not match the authenticated customer", result.error
    assert_equal :unprocessable_entity, result.error_status
  end
end
