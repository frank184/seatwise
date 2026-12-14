require "test_helper"

class Reservations::Customer::ShowTest < ActiveSupport::TestCase
  test "returns only a reservation owned by the customer principal" do
    customer = customers(:one)
    reservation = reservations(:one)

    result =
      Reservations::Customer::Show.call(
        principal: Principals::Resolver.call(customer:),
        attributes: {
          id: reservation.id
        }
      )

    assert_equal reservation, result
  end

  test "does not find another customer's reservation" do
    assert_raises(ActiveRecord::RecordNotFound) do
      Reservations::Customer::Show.call(
        principal: Principals::Resolver.call(customer: customers(:one)),
        attributes: {
          id: reservations(:two).id
        }
      )
    end
  end
end
