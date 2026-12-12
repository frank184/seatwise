require "test_helper"

class Principals::ResolverTest < ActiveSupport::TestCase
  test "resolves a customer or guest principal from supplied authenticated identities" do
    customer = Object.new
    guest = Object.new

    assert_equal Principals::Principal.new(type: :customer, identity: customer),
                 Principals::Resolver.call(customer:)
    assert_equal Principals::Principal.new(type: :guest, identity: guest),
                 Principals::Resolver.call(guest:)
  end

  test "returns nil when no principal is supplied" do
    assert_nil Principals::Resolver.call
  end

  test "rejects ambiguous principals" do
    assert_raises(Principals::Resolver::AmbiguousPrincipal) do
      Principals::Resolver.call(customer: Object.new, guest: Object.new)
    end
  end
end
