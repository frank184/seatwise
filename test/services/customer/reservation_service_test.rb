require "test_helper"

class Customer::ReservationServiceTest < ActiveSupport::TestCase
  test "requires a valid customer email and quantity before querying inventory" do
    principal = Principals::Resolver.call(customer: customers(:one))

    result =
      Customer::ReservationService.call(
        operation: :create,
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

  test "rejects operations that are not implemented for customers yet" do
    assert_raises(ArgumentError) do
      Customer::ReservationService.call(
        operation: :verify_ticket,
        principal: Principals::Resolver.call(customer: customers(:one)),
        attributes: {
        }
      )
    end
  end
end
