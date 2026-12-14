require "test_helper"

class DevelopmentOauthClientsTest < ActiveSupport::TestCase
  test "does not seed development clients outside development" do
    assert_empty DevelopmentOauthClients.seed!(environment: :test)
  end

  test "seeds the expected public clients and is idempotent" do
    first_run = DevelopmentOauthClients.seed!(environment: :development)
    second_run = DevelopmentOauthClients.seed!(environment: :development)

    assert_equal 2, first_run.size
    assert_equal first_run.map(&:id), second_run.map(&:id)
    assert_equal ["Seatwise Portal", "Seatwise Development OAuth Client"], second_run.map(&:name)
    assert second_run.all? do |client|
      client.scopes.split.sort == %w[reservations:manage reservations:read]
    end
    assert_equal [false, false], second_run.map(&:confidential)
  end
end
