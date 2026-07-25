require "rails_helper"

# The limiter is now live in test (config.cache_store = :memory_store) and Rails.cache is
# cleared before every example (rails_helper), so counters don't leak between examples.
RSpec.describe "Rate limiting", type: :request do
  describe "global scope (applies to every BaseController endpoint)" do
    it "returns 429 rate_limited once the per-IP global limit is exceeded" do
      # `rate_limit to:` is resolved at class-load time from this same ENV default, so we
      # read it the same way rather than stubbing (a runtime stub can't reach the already
      # captured value). /api/v1/status is public and carries only the global scope.
      limit = ENV.fetch("RATE_LIMIT_REQUESTS", 300).to_i

      statuses = Array.new(limit + 1) do
        get "/api/v1/status"
        response.status
      end

      expect(statuses.count(200)).to eq(limit)
      expect(statuses.last).to eq(429)
      expect(json_body["error_code"]).to eq("rate_limited")
    end
  end

  describe "auth scope (stricter, 10/min — separate from global)" do
    it "lets 10 failed logins through as invalid_credentials, then 429s the 11th" do
      10.times do
        post_json "/api/v1/auth/login", params: { email: "ghost@example.com", password: "x" }
        expect(json_body["error_code"]).to eq("invalid_credentials")
      end

      post_json "/api/v1/auth/login", params: { email: "ghost@example.com", password: "x" }

      expect(response).to have_http_status(:too_many_requests)
      expect(json_body["error_code"]).to eq("rate_limited")
    end
  end

  describe "account scope (5/min)" do
    it "lets 5 forgot_password calls through, then 429s the 6th" do
      5.times do
        post_json "/api/v1/account/forgot_password", params: { email: "nobody@example.com" }
        expect(response).to have_http_status(:ok)
      end

      post_json "/api/v1/account/forgot_password", params: { email: "nobody@example.com" }

      expect(response).to have_http_status(:too_many_requests)
      expect(json_body["error_code"]).to eq("rate_limited")
    end
  end

  it "resets counters between examples — a fresh example is not immediately throttled" do
    # If the auth counter leaked from the example above, this lone login would 429.
    post_json "/api/v1/auth/login", params: { email: "ghost@example.com", password: "x" }

    expect(response).to have_http_status(:unauthorized)
    expect(json_body["error_code"]).to eq("invalid_credentials")
  end
end
