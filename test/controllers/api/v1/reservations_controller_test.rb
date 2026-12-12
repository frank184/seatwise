require "test_helper"

module Api
  module V1
    class ReservationsControllerTest < ActionDispatch::IntegrationTest
      include ActiveSupport::Testing::TimeHelpers

      setup do
        travel_to Time.zone.local(2026, 11, 9, 12)
        @guest, @guest_token = Guest.issue!
        @event =
          Event.create!(
            venue: venues(:one),
            name: "Reservation API test",
            start_time: 1.day.from_now,
            end_time: 1.day.from_now + 2.hours,
            ticket_price_cents: 1_000,
            layout_snapshot: {
              "rows" => [
                { "row_id" => 17, "label" => "Front", "allocation_order" => 1, "seat_count" => 8 },
                { "row_id" => 29, "label" => "Rear", "allocation_order" => 2, "seat_count" => 8 }
              ]
            }
          )
      end

      teardown { travel_back }

      test "creates one five-minute hold with the server-allocated adjacent seats" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 3,
               email: "  Buyer@Example.com  "
             },
             headers: {
               "Idempotency-Key" => "reservation-create-1"
             },
             as: :json

        assert_response :created
        assert_equal "no-store", response.headers["Cache-Control"]
        body = response.parsed_body
        assert_equal @event.id, body.fetch("event_id")
        assert_equal 17, body.fetch("row_id")
        assert_equal 1, body.fetch("seat_start")
        assert_equal 3, body.fetch("seat_end")
        assert_equal "held", body.fetch("status")
        assert_equal 5.minutes.from_now.iso8601, Time.iso8601(body.fetch("expires_at")).iso8601
        assert_equal "buyer@example.com", Reservation.find(body.fetch("id")).customer.email
        assert_equal Guest.last, Reservation.find(body.fetch("id")).guest
      end

      test "dispatches guest reservation creation with the resolved guest and filtered attributes" do
        reservation = reservations(:one)
        result =
          Reservations::Customer::Create::Result.new(
            reservation:,
            status: :created,
            error: nil,
            error_status: nil
          )
        dispatched = nil
        dispatch =
          lambda do |operation:, principal:, attributes:|
            dispatched = { operation:, principal:, attributes: }
            result
          end

        with_dispatch_stub(dispatch) do
          post api_v1_reservations_path,
               params: {
                 event_id: @event.id,
                 quantity: 2,
                 email: "guest@example.com",
                 ignored: "not forwarded"
               },
               headers: {
                 "Idempotency-Key" => "dispatch-guest-create"
               },
               as: :json
        end

        assert_response :created
        assert_equal :create, dispatched.fetch(:operation)
        assert_equal :guest, dispatched.fetch(:principal).type
        assert_equal @guest, dispatched.fetch(:principal).identity
        assert_equal @event.id, dispatched.fetch(:attributes).fetch(:event_id)
        assert_equal "guest@example.com", dispatched.fetch(:attributes).fetch(:email)
        assert_equal "dispatch-guest-create", dispatched.fetch(:attributes).fetch(:idempotency_key)
        assert_nil dispatched.fetch(:attributes)[:ignored]
      end

      test "rejects a hold without a guest credential" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             headers: {
               "Authorization" => "",
               "Idempotency-Key" => "reservation-no-guest-1"
             },
             as: :json

        assert_response :unauthorized
        assert_empty @event.reservations
      end

      test "guest authorization is independent of browser origin metadata" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             headers: {
               "Origin" => "https://attacker.example",
               "Idempotency-Key" => "reservation-cross-origin-1"
             },
             as: :json

        assert_response :created
        assert_equal @guest.id, Reservation.find(response.parsed_body.fetch("id")).guest_id
      end

      test "does not accept a cookie when an unsupported Authorization scheme is present" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             headers: {
               "Authorization" => "Bearer invalid-token",
               "Cookie" => "guest=#{@guest_token}",
               "Idempotency-Key" => "reservation-invalid-bearer-1"
             },
             as: :json

        assert_response :unauthorized
        assert_empty @event.reservations
      end

      test "a guest cookie alone cannot authorize a reservation" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             headers: {
               "Authorization" => "",
               "Cookie" => "guest=#{@guest_token}",
               "Idempotency-Key" => "reservation-cookie-only-1"
             },
             as: :json

        assert_response :unauthorized
        assert_empty @event.reservations
      end

      test "a different guest cannot replay another guest's idempotency key" do
        headers = { "Idempotency-Key" => "reservation-other-guest-replay-1" }
        params = { event_id: @event.id, quantity: 2, email: "buyer@example.com" }
        post api_v1_reservations_path, params:, headers:, as: :json
        assert_response :created
        original_id = response.parsed_body.fetch("id")

        post api_v1_guest_sessions_path, params: {}, as: :json
        other_secret = response.parsed_body.fetch("guest_token")
        post api_v1_reservations_path,
             params:,
             headers: headers.merge("Authorization" => "Guest #{other_secret}"),
             as: :json

        assert_response :conflict
        assert_equal original_id,
                     @event
                       .reservations
                       .find_by!(idempotency_key: headers.fetch("Idempotency-Key"))
                       .id
        assert_equal 1, @event.reservations.count
      end

      test "another guest cannot cancel this guest's hold" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-other-guest-cancel-1"
             },
             as: :json
        reservation = Reservation.find(response.parsed_body.fetch("id"))
        post api_v1_guest_sessions_path, params: {}, as: :json
        other_secret = response.parsed_body.fetch("guest_token")

        delete api_v1_reservation_path(reservation),
               headers: {
                 "Authorization" => "Guest #{other_secret}"
               }

        assert_response :not_found
        assert reservation.reload.held?
      end

      test "replays the same hold for the same idempotency key and request" do
        headers = { "Idempotency-Key" => "reservation-replay-1" }
        params = { event_id: @event.id, quantity: 2, email: "buyer@example.com" }

        post api_v1_reservations_path, params: params, headers: headers, as: :json
        first_id = response.parsed_body.fetch("id")
        assert_response :created

        post api_v1_reservations_path, params: params, headers: headers, as: :json

        assert_response :ok
        assert_equal first_id, response.parsed_body.fetch("id")
        assert_equal 1,
                     @event
                       .reservations
                       .where(idempotency_key: headers.fetch("Idempotency-Key"))
                       .count
      end

      test "schedules expiry once at the hold deadline and not on idempotent replay" do
        headers = { "Idempotency-Key" => "reservation-expiry-schedule-1" }
        params = { event_id: @event.id, quantity: 2, email: "buyer@example.com" }

        assert_enqueued_jobs 1, only: ExpireReservationJob do
          post api_v1_reservations_path, params:, headers:, as: :json
        end

        assert_response :created
        reservation_id = response.parsed_body.fetch("id")
        reservation = @event.reservations.find(reservation_id)
        assert_enqueued_with(
          job: ExpireReservationJob,
          args: [reservation.id],
          at: reservation.hold_expires_at
        )
        assert_no_enqueued_jobs(only: ExpireReservationJob) do
          post api_v1_reservations_path, params:, headers:, as: :json
        end

        assert_response :ok
        assert_equal reservation_id, response.parsed_body.fetch("id")
      end

      test "reuses seats from an expired hold during a new allocation" do
        old_reservation =
          @event.reservations.create!(
            customer: customers(:one),
            guest: @guest,
            row_id: 17,
            seat_range: 1...4,
            status: :held,
            hold_expires_at: 1.second.ago
          )

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 3,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-reuse-expired-seats-1"
             },
             as: :json

        assert_response :created
        assert_equal 1, response.parsed_body.fetch("seat_start")
        assert_equal 3, response.parsed_body.fetch("seat_end")
        assert old_reservation.reload.expired?
      end

      test "rejects reuse of an idempotency key with different request details" do
        headers = { "Idempotency-Key" => "reservation-conflict-1" }
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com"
             },
             headers: headers,
             as: :json
        assert_response :created

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 3,
               email: "buyer@example.com"
             },
             headers: headers,
             as: :json

        assert_response :conflict
      end

      test "rejects invalid quantities and requests without an idempotency key" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 0,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-invalid-1"
             },
             as: :json
        assert_response :unprocessable_entity

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com"
             },
             as: :json
        assert_response :bad_request
      end

      test "rejects an unavailable quantity without creating a partial hold" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 6,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-full-1"
             },
             as: :json
        assert_response :created

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 6,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-full-2"
             },
             as: :json
        assert_response :created

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 6,
               email: "buyer@example.com"
             },
             headers: {
               "Idempotency-Key" => "reservation-full-3"
             },
             as: :json

        assert_response :conflict
        assert_equal 0, @event.reservations.where(idempotency_key: "reservation-full-3").count
      end

      test "creates a hold for the exact client-selected row and seats" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com",
               row_id: 29,
               seat_start: 5,
               seat_end: 6
             },
             headers: {
               "Idempotency-Key" => "reservation-selected-seats-1"
             },
             as: :json

        assert_response :created
        assert_equal 29, response.parsed_body.fetch("row_id")
        assert_equal 5, response.parsed_body.fetch("seat_start")
        assert_equal 6, response.parsed_body.fetch("seat_end")
      end

      test "rejects a selected range when its quantity does not match" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com",
               row_id: 29,
               seat_start: 5,
               seat_end: 7
             },
             headers: {
               "Idempotency-Key" => "reservation-range-mismatch-1"
             },
             as: :json

        assert_response :unprocessable_entity
      end

      test "rejects incomplete selected-seat coordinates" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com",
               row_id: 29,
               seat_start: 5
             },
             headers: {
               "Idempotency-Key" => "reservation-partial-range-1"
             },
             as: :json

        assert_response :unprocessable_entity
        assert_equal "unprocessable_entity", response.parsed_body.dig("error", "code")
      end

      test "rejects malformed selected-seat coordinates instead of allocating another range" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 1,
               email: "buyer@example.com",
               row_id: [],
               seat_start: 4,
               seat_end: 4
             },
             headers: {
               "Idempotency-Key" => "reservation-malformed-coordinates-1"
             },
             as: :json

        assert_response :unprocessable_entity
        assert_equal "row_id, seat_start, and seat_end must be positive integers",
                     response.parsed_body.dig("error", "message")
        assert_empty @event.reservations
      end

      test "rejects selected seats beyond the requested row" do
        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com",
               row_id: 29,
               seat_start: 8,
               seat_end: 9
             },
             headers: {
               "Idempotency-Key" => "reservation-out-of-bounds-1"
             },
             as: :json

        assert_response :unprocessable_entity
        assert_equal 0, @event.reservations.count
      end

      test "rejects selected seats that are already reserved" do
        @event.reservations.create!(
          customer: customers(:one),
          row_id: 29,
          seat_range: 5...7,
          status: :held,
          hold_expires_at: 5.minutes.from_now
        )

        post api_v1_reservations_path,
             params: {
               event_id: @event.id,
               quantity: 2,
               email: "buyer@example.com",
               row_id: 29,
               seat_start: 5,
               seat_end: 6
             },
             headers: {
               "Idempotency-Key" => "reservation-selected-taken-1"
             },
             as: :json

        assert_response :conflict
        assert_equal 0,
                     @event
                       .reservations
                       .where(idempotency_key: "reservation-selected-taken-1")
                       .count
      end

      test "coordinates are part of the idempotency fingerprint" do
        headers = { "Idempotency-Key" => "reservation-selected-replay-1" }
        params = {
          event_id: @event.id,
          quantity: 2,
          email: "buyer@example.com",
          row_id: 29,
          seat_start: 5,
          seat_end: 6
        }
        post api_v1_reservations_path, params:, headers:, as: :json
        assert_response :created

        post api_v1_reservations_path,
             params: params.merge(seat_start: 6, seat_end: 7),
             headers:,
             as: :json

        assert_response :conflict
      end

      test "destroy cancels a held reservation and returns a successful response" do
        reservation =
          @event.reservations.create!(
            customer: customers(:one),
            guest: @guest,
            row_id: 17,
            seat_range: 1...2,
            status: :held,
            hold_expires_at: 5.minutes.from_now
          )

        delete api_v1_reservation_path(reservation)

        assert_response :success
        assert_equal "cancelled", response.parsed_body.fetch("status")
        assert reservation.reload.cancelled?
      end

      private

      def with_dispatch_stub(replacement)
        original = Reservations::Dispatch.method(:call)
        Reservations::Dispatch.define_singleton_method(:call, &replacement)
        yield
      ensure
        Reservations::Dispatch.define_singleton_method(:call, original)
      end

      def post(path, **args)
        args[:headers] = { "Authorization" => "Guest #{@guest_token}" }.merge(args[:headers] || {})
        super(path, **args)
      end

      def delete(path, **args)
        args[:headers] = { "Authorization" => "Guest #{@guest_token}" }.merge(args[:headers] || {})
        super(path, **args)
      end
    end
  end
end
