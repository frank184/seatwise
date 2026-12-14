require "test_helper"

module Portal
  module Customer
    class RoutesTest < ActionDispatch::IntegrationTest
      test "existing customer pages keep their URLs and resolve namespaced views" do
        get root_path
        assert_response :success

        get event_path(events(:one))
        assert_response :success

        get sign_in_path
        assert_response :success

        get status_path
        assert_response :success

        get design_system_path
        assert_response :success
      end
    end
  end
end
