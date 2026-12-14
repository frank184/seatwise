require "test_helper"

module Api
  module V1
    class HealthControllerTest < ActionDispatch::IntegrationTest
      test "returns the V1 API health response" do
        get api_v1_health_path

        assert_response :success
        assert_equal({ "status" => "ok", "api_version" => "v1" }, response.parsed_body)
      end
    end
  end
end
