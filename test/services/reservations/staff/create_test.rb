require "test_helper"

class Reservations::Staff::CreateTest < ActiveSupport::TestCase
  test "raises for every operation while staff reservation flows are unimplemented" do
    assert_raises(Reservations::Staff::Create::NotImplemented) do
      Reservations::Staff::Create.call(
        operation: :create,
        principal: Principals::Resolver.call(staff: Object.new),
        attributes: Hash[]
      )
    end
  end
end
