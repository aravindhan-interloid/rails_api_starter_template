require "rails_helper"

# End-to-end proof that a soft-deleted (discarded) user is fully locked out: login,
# existing access tokens, and refresh tokens all stop working, and they can't be
# enumerated via password reset.
RSpec.describe "Discarded user access", type: :request do
  let(:password) { "Password123!" }

  describe "login" do
    it "is rejected identically to an unknown email (no existence leak)" do
      user = create(:user, :confirmed, password: password)
      user.discard!

      post_json "/api/v1/auth/login", params: { email: user.email, password: password }
      discarded = json_body
      discarded_status = response.status

      post_json "/api/v1/auth/login", params: { email: "never@example.com", password: password }
      unknown = json_body

      expect(discarded_status).to eq(401)
      expect(discarded["error_code"]).to eq("invalid_credentials")
      expect(discarded["error_code"]).to eq(unknown["error_code"])
      expect(discarded["message"]).to eq(unknown["message"])
    end
  end

  describe "existing access token" do
    it "is rejected once the user is discarded (401 unauthorized)" do
      user = create(:user, :confirmed)
      token = auth_header_for(user)

      # Works before discard.
      get "/api/v1/auth/me", headers: { "Authorization" => token }
      expect(response).to have_http_status(:ok)

      user.discard!

      get "/api/v1/auth/me", headers: { "Authorization" => token }
      expect(response).to have_http_status(:unauthorized)
      expect(json_body["error_code"]).to eq("unauthorized")
    end
  end

  describe "existing refresh token" do
    it "is revoked at discard time and cannot mint new tokens" do
      user = create(:user, :confirmed)
      _record, raw = RefreshToken.issue!(user: user)

      expect { user.discard! }
        .to change { RefreshToken.active.where(user: user).count }.to(0)
      # Revoked at discard time (Batch 2's after_discard), not lazily on use.
      expect(RefreshToken.find_by_raw(raw).revoked_at).to be_present

      post_json "/api/v1/auth/refresh", params: { refresh_token: raw }

      expect(response).to have_http_status(:unauthorized)
      expect(json_body["data"]).to be_nil
    end
  end

  describe "forgot_password" do
    it "returns the same generic message and enqueues no email" do
      user = create(:user, :confirmed)
      user.discard!

      expect do
        post_json "/api/v1/account/forgot_password", params: { email: user.email }
      end.not_to have_enqueued_mail(UserMailer, :password_reset_email)

      expect(response).to have_http_status(:ok)
      expect(json_body["success"]).to be(true)
      expect(json_body["message"]).to match(/if that account exists/i)
    end
  end
end
