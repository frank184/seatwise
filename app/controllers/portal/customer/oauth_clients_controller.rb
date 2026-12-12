module Portal
  module Customer
    class OauthClientsController < Portal::OauthClientsController
      def reservations
        @client_id = portal_oauth_client.uid
        @redirect_uri = portal_callback_uri
        @return_to = account_reservations_path
      end
    end
  end
end
