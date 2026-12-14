require "test_helper"

class Reservations::Customer::CancelTest < ActiveSupport::TestCase
  test "cancels an owned active hold" do
    reservation = reservations(:one)
    principal = Principals::Resolver.call(customer: customers(:one))

    result = Reservations::Customer::Cancel.call(principal:, attributes: { reservation: })

    assert_equal reservation, result
    assert_equal "cancelled", reservation.reload.status
  end

  test "rejects a principal that does not own the reservation" do
    assert_raises(ArgumentError) do
      Reservations::Customer::Cancel.call(
        principal: Principals::Resolver.call(customer: customers(:two)),
        attributes: {
          reservation: reservations(:one)
        }
      )
    end
  end

  test "allows the owning guest to cancel their hold" do
    guest, = Guest.issue!
    reservation =
      Event
        .create!(
          venue: venues(:one),
          name: "Guest cancellation test",
          start_time: 1.day.from_now,
          end_time: 1.day.from_now + 2.hours,
          ticket_price_cents: 1_000,
          layout_snapshot: {
            "rows" => [{ "row_id" => 1, "seat_count" => 8 }]
          }
        )
        .reservations
        .create!(
          customer: customers(:one),
          guest:,
          row_id: 1,
          seat_range: 1...2,
          status: :held,
          hold_expires_at: 5.minutes.from_now
        )

    Reservations::Customer::Cancel.call(
      principal: Principals::Resolver.call(guest:),
      attributes: {
        reservation:
      }
    )

    assert_equal "cancelled", reservation.reload.status
  end
end
