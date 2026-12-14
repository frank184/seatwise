require "test_helper"

class Reservations::Customer::CreateTest < ActiveSupport::TestCase
  setup do
    @event =
      Event.create!(
        venue: venues(:one),
        name: "Customer create service test",
        start_time: 1.day.from_now,
        end_time: 1.day.from_now + 2.hours,
        ticket_price_cents: 1_000,
        layout_snapshot: {
          "rows" => [{ "row_id" => 17, "allocation_order" => 1, "seat_count" => 8 }]
        }
      )
    @principal = Principals::Resolver.call(customer: customers(:one))
  end

  test "requires a valid customer email and quantity before querying inventory" do
    result =
      Reservations::Customer::Create.call(
        principal: @principal,
        attributes: {
          event_id: @event.id,
          email: "wrong@example.com",
          quantity: 0
        }
      )

    assert_equal "Reservation customer does not match the authenticated customer", result.error
    assert_equal :unprocessable_entity, result.error_status
  end

  test "allocates the requested quantity and replays an identical idempotency key" do
    attributes = attributes_for_create

    first_result = Reservations::Customer::Create.call(principal: @principal, attributes:)
    replay_result = Reservations::Customer::Create.call(principal: @principal, attributes:)

    assert first_result.success?
    assert_equal :created, first_result.status
    assert_equal 17, first_result.reservation.row_id
    assert_equal 1...3, first_result.reservation.seat_range
    assert_equal :ok, replay_result.status
    assert_equal first_result.reservation.id, replay_result.reservation.id
    assert_equal 1, @event.reservations.count
  end

  test "rejects reuse of an idempotency key with different reservation details" do
    attributes = attributes_for_create
    Reservations::Customer::Create.call(principal: @principal, attributes:)

    result =
      Reservations::Customer::Create.call(
        principal: @principal,
        attributes: attributes.merge(quantity: 3)
      )

    assert_equal "Idempotency-Key was already used with different booking details", result.error
    assert_equal :conflict, result.error_status
    assert_equal 1, @event.reservations.count
  end

  test "does not allocate seats already held by another reservation" do
    @event.reservations.create!(
      customer: customers(:two),
      row_id: 17,
      seat_range: 1...3,
      status: :held,
      hold_expires_at: 5.minutes.from_now
    )

    result =
      Reservations::Customer::Create.call(
        principal: @principal,
        attributes: attributes_for_create(row_id: 17, seat_start: 1, seat_end: 2)
      )

    assert_equal "Those seats are no longer available", result.error
    assert_equal :conflict, result.error_status
  end

  test "expires an elapsed hold before allocating its seats again" do
    expired =
      @event.reservations.create!(
        customer: customers(:two),
        row_id: 17,
        seat_range: 1...3,
        status: :held,
        hold_expires_at: 1.second.ago
      )

    result =
      Reservations::Customer::Create.call(
        principal: @principal,
        attributes: attributes_for_create(row_id: 17, seat_start: 1, seat_end: 2)
      )

    assert result.success?
    assert expired.reload.expired?
    assert_equal 1...3, result.reservation.seat_range
  end

  private

  def attributes_for_create(**attributes)
    {
      event_id: @event.id,
      email: customers(:one).email,
      quantity: 2,
      idempotency_key: "customer-create-service-test",
      **attributes
    }
  end
end
