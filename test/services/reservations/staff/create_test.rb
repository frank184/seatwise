require "test_helper"

class Reservations::Staff::CreateTest < ActiveSupport::TestCase
  test "raises for every operation while staff reservation flows are unimplemented" do
    principal = Principals::Resolver.call(staff: Object.new)

    %i[create index show cancel].each do |operation|
      assert_raises(Reservations::Staff::Create::NotImplemented) do
        Reservations::Dispatch.call(operation:, principal:, attributes: {})
      end
    end
  end
end
