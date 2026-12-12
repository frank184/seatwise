require "test_helper"

class Staff::ReservationServiceTest < ActiveSupport::TestCase
  test "raises for every operation while staff reservation flows are unimplemented" do
    assert_raises(Staff::ReservationService::NotImplemented) do
      Staff::ReservationService.call(
        operation: :create,
        principal: Principals::Resolver.call(staff: Object.new),
        attributes: {
        }
      )
    end
  end
end
