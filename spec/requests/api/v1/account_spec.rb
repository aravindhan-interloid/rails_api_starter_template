require "swagger_helper"

RSpec.describe "Account API", type: :request do
  path "/api/v1/account/forgot_password" do
    post "Request a password reset" do
      tags "Account"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object, properties: { email: { type: :string } }, required: %w[email]
      }

      response "200", "generic message (existing email)" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        before { create(:user, email: "known@example.com") }

        let(:body) { { email: "known@example.com" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end

      response "200", "generic message (nonexistent email — no enumeration)" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:body) { { email: "nobody@example.com" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end
    end
  end

  path "/api/v1/account/reset_password" do
    post "Reset the password with a token" do
      tags "Account"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: { token: { type: :string }, password: { type: :string } },
        required: %w[token password]
      }

      response "200", "password reset" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:user) { create(:user) }
        let(:body) { { token: user.generate_token_for(:password_reset), password: "NewPassword123!" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end

      response "422", "invalid token" do
        schema "$ref" => "#/components/schemas/ErrorResponse"
        let(:body) { { token: "bad-token", password: "NewPassword123!" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["error_code"]).to eq("invalid_token") }
      end
    end
  end

  path "/api/v1/account/confirm_email" do
    post "Confirm the email with a token" do
      tags "Account"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object, properties: { token: { type: :string } }, required: %w[token]
      }

      response "200", "email confirmed" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:user) { create(:user) }
        let(:body) { { token: user.generate_token_for(:email_confirmation) } }
        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end

      response "422", "invalid token" do
        schema "$ref" => "#/components/schemas/ErrorResponse"
        let(:body) { { token: "bad-token" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["error_code"]).to eq("invalid_token") }
      end
    end
  end

  path "/api/v1/account/resend_confirmation" do
    post "Resend the confirmation email" do
      tags "Account"
      consumes "application/json"
      produces "application/json"
      parameter name: :body, in: :body, schema: {
        type: :object, properties: { email: { type: :string } }, required: %w[email]
      }

      response "200", "generic message" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:body) { { email: "someone@example.com" } }
        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end
    end
  end

  # Effect-level assertions (plain request specs) — the rswag blocks above only prove the
  # envelope; these prove the DB/side-effects.
  describe "confirm_email effects" do
    it "sets confirmed_at (nil -> present) for a valid token" do
      user = create(:user)
      expect(user.confirmed_at).to be_nil

      post_json "/api/v1/account/confirm_email",
                params: { token: user.generate_token_for(:email_confirmation) }

      expect(response).to have_http_status(:ok)
      expect(user.reload.confirmed_at).to be_present
    end

    it "rejects the same token used twice (auto-invalidated) and leaves confirmed_at unchanged" do
      user = create(:user)
      token = user.generate_token_for(:email_confirmation)

      post_json "/api/v1/account/confirm_email", params: { token: token }
      expect(response).to have_http_status(:ok)
      confirmed_at = user.reload.confirmed_at
      expect(confirmed_at).to be_present

      post_json "/api/v1/account/confirm_email", params: { token: token }
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body["error_code"]).to eq("invalid_token")
      expect(user.reload.confirmed_at).to eq(confirmed_at)
    end

    it "rejects a garbage token and leaves confirmed_at nil" do
      user = create(:user)

      post_json "/api/v1/account/confirm_email", params: { token: "not-a-real-token" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body["error_code"]).to eq("invalid_token")
      expect(user.reload.confirmed_at).to be_nil
    end
  end

  describe "resend_confirmation effects" do
    it "enqueues a confirmation email for an unconfirmed user" do
      user = create(:user) # unconfirmed

      expect do
        post_json "/api/v1/account/resend_confirmation", params: { email: user.email }
      end.to have_enqueued_mail(UserMailer, :confirmation_email)

      expect(response).to have_http_status(:ok)
    end

    it "enqueues nothing for an already-confirmed user (same generic response)" do
      user = create(:user, :confirmed)

      expect do
        post_json "/api/v1/account/resend_confirmation", params: { email: user.email }
      end.not_to have_enqueued_mail(UserMailer, :confirmation_email)

      expect(response).to have_http_status(:ok)
      expect(json_body["success"]).to be(true)
    end

    it "enqueues nothing for a nonexistent email (same generic response)" do
      expect do
        post_json "/api/v1/account/resend_confirmation", params: { email: "nobody@example.com" }
      end.not_to have_enqueued_mail(UserMailer, :confirmation_email)

      expect(response).to have_http_status(:ok)
      expect(json_body["success"]).to be(true)
    end
  end
end
