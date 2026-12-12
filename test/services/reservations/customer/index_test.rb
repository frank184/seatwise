require "test_helper"

class Reservations::Customer::IndexTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  test "expires due holds before returning customer-filtered reservations" do
    travel_to Time.zone.local(2026, 11, 13, 20)
    customer = customers(:one)

    result =
      Reservations::Customer::Index.call(
        principal: Principals::Resolver.call(customer:),
        attributes: {
          status: "history",
          page: 1
        }
      )

    assert_equal [reservations(:one).id], result.reservations.map(&:id)
    assert_equal "expired", reservations(:one).reload.status
    assert_equal 1, result.total_count
    assert_equal [{ id: venues(:one).id, name: venues(:one).name }], result.venues
  ensure
    travel_back
  end

  test "rejects a guest principal for customer reservation listing" do
    guest = Guest.issue!.first

    assert_raises(ArgumentError) do
      Reservations::Customer::Index.call(
        principal: Principals::Resolver.call(guest:),
        attributes: Hash[]
      )
    end
  end
end
