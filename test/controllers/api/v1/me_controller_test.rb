require "test_helper"

module Api
  module V1
    class MeControllerTest < ActionDispatch::IntegrationTest
      setup do
        @client =
          Doorkeeper::Application.create!(
            name: "Current user API client",
            redirect_uri: "https://client.example.test/callback",
            scopes: "reservations:read reservations:manage",
            confidential: false,
            secret: nil
          )
      end

      test "requires an explicit customer bearer token" do
        get api_v1_me_path, headers: { "Cookie" => "portal_session=present" }

        assert_response :unauthorized
      end

      test "requires the reservations read scope" do
        get api_v1_me_path,
            headers: bearer(token_for(customers(:one), scopes: "reservations:manage"))

        assert_response :forbidden
      end

      test "returns the verified customer identity without caching" do
        customer = customers(:one)
        customer.update!(email_verified_at: Time.current)

        get api_v1_me_path, headers: bearer(token_for(customer, scopes: "reservations:read"))

        assert_response :success
        assert_equal "no-store", response.headers["Cache-Control"]
        assert_equal customer.id, response.parsed_body.dig("data", "id")
        assert_equal customer.email, response.parsed_body.dig("data", "email")
        assert_equal "v1", response.parsed_body.dig("meta", "api_version")
      end

      private

      def token_for(customer, scopes:)
        Doorkeeper::AccessToken.create!(
          application: @client,
          resource_owner: customer,
          scopes:,
          expires_in: 15.minutes.to_i
        )
      end

      def bearer(token)
        { "Authorization" => "Bearer #{token.plaintext_token}" }
      end
    end
  end
end
