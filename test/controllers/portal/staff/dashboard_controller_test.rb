require "test_helper"

module Portal
  module Staff
    class DashboardControllerTest < ActionDispatch::IntegrationTest
      test "renders the independent staff portal shell without requiring customer sign-in" do
        get staff_root_path

        assert_response :success
        assert_select "title", "Staff Portal · Seatwise"
        assert_select "header", text: /Seatwise Staff/
        assert_select "[role=status]", text: /Staff tools are not available yet/
      end
    end
  end
end
