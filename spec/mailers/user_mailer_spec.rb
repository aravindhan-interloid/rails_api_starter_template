require "rails_helper"

RSpec.describe UserMailer do
  let(:user) { create(:user, email: "recipient@example.com") }

  describe "confirmation_email" do
    let(:token) { user.generate_token_for(:email_confirmation) }
    let(:mail)  { described_class.confirmation_email(user, token) }

    it "renders without raising" do
      expect { mail.body }.not_to raise_error
    end

    it "sets the subject, recipient and from address" do
      expect(mail.subject).to eq("Confirm your email")
      expect(mail.to).to eq([ "recipient@example.com" ])
      expect(mail.from).to eq([ ENV.fetch("MAILER_FROM", "no-reply@example.com") ])
    end

    it "includes the confirm URL with the token and the 24-hour expiry" do
      body = mail.body.encoded
      expect(body).to include("/confirm-email?token=#{token}")
      expect(body).to include("24 hours")
    end

    it "carries a token that resolves back to the user" do
      expect(User.find_by_token_for(:email_confirmation, token)).to eq(user)
    end
  end

  describe "password_reset_email" do
    let(:token) { user.generate_token_for(:password_reset) }
    let(:mail)  { described_class.password_reset_email(user, token) }

    it "renders without raising" do
      expect { mail.body }.not_to raise_error
    end

    it "sets the subject and recipient" do
      expect(mail.subject).to eq("Reset your password")
      expect(mail.to).to eq([ "recipient@example.com" ])
    end

    it "includes the reset URL with the token, the 30-minute expiry and the ignore line" do
      body = mail.body.encoded
      expect(body).to include("/reset-password?token=#{token}")
      expect(body).to include("30 minutes")
      expect(body).to match(/didn't request this/i)
    end

    it "carries a token that resolves back to the user" do
      expect(User.find_by_token_for(:password_reset, token)).to eq(user)
    end
  end
end
