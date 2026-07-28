require "swagger_helper"

RSpec.describe "Avatars API", type: :request do
  path "/api/v1/users/{id}/avatar" do
    parameter name: :id, in: :path, schema: { type: :string }

    put "Upload an avatar (multipart)" do
      tags "Avatars"
      consumes "multipart/form-data"
      produces "application/json"
      security [ bearerAuth: [] ]
      parameter name: :avatar, in: :formData, schema: { type: :string, format: :binary }

      response "200", "avatar uploaded (own record, PNG)" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:user) { create(:user, :member) }
        let(:id) { user.id }
        let(:Authorization) { auth_header_for(user) }
        let(:avatar) { avatar_upload }
        run_test! do |response|
          expect(JSON.parse(response.body)["data"]["avatar_url"]).to be_present
        end
      end

      response "422", "invalid content type" do
        schema "$ref" => "#/components/schemas/ErrorResponse"
        let(:user) { create(:user, :member) }
        let(:id) { user.id }
        let(:Authorization) { auth_header_for(user) }
        let(:avatar) { non_image_upload }
        run_test! do |response|
          expect(JSON.parse(response.body)["error_code"]).to eq("validation_failed")
        end
      end

      response "403", "forbidden (another user's avatar)" do
        schema "$ref" => "#/components/schemas/ErrorResponse"
        let(:user) { create(:user, :member) }
        let(:other) { create(:user) }
        let(:id) { other.id }
        let(:Authorization) { auth_header_for(user) }
        let(:avatar) { avatar_upload }
        run_test! do |response|
          expect(JSON.parse(response.body)["error_code"]).to eq("forbidden")
        end
      end
    end

    delete "Remove the avatar" do
      tags "Avatars"
      produces "application/json"
      security [ bearerAuth: [] ]

      response "200", "avatar removed" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:user) { create(:user, :member) }
        let(:id) { user.id }
        let(:Authorization) { auth_header_for(user) }
        before { user.avatar.attach(avatar_upload) }

        run_test! { |resp| expect(JSON.parse(resp.body)["success"]).to be true }
      end
    end
  end

  path "/api/v1/users/{id}/avatar_presign" do
    parameter name: :id, in: :path, schema: { type: :string }

    post "Create a presigned direct-upload URL" do
      tags "Avatars"
      consumes "application/json"
      produces "application/json"
      security [ bearerAuth: [] ]
      parameter name: :body, in: :body, schema: {
        type: :object,
        properties: {
          filename: { type: :string }, byte_size: { type: :integer },
          checksum: { type: :string }, content_type: { type: :string }
        },
        required: %w[filename byte_size checksum content_type]
      }

      response "200", "presigned upload created" do
        schema "$ref" => "#/components/schemas/SuccessResponse"
        let(:user) { create(:user, :member) }
        let(:id) { user.id }
        let(:Authorization) { auth_header_for(user) }
        let(:body) do
          { filename: "avatar.png", byte_size: 70, checksum: "dGVzdA==", content_type: "image/png" }
        end
        run_test! do |response|
          data = JSON.parse(response.body)["data"]
          expect(data).to include("signed_id", "direct_upload")
          expect(data["direct_upload"]).to include("url", "headers")
        end
      end
    end
  end

  # Negative cases as plain request specs (kept out of the OpenAPI doc set).
  describe "avatar negative cases" do
    let(:owner) { create(:user, :member) }

    def as(user) = { "Authorization" => auth_header_for(user) }

    describe "PUT /api/v1/users/:id/avatar" do
      it "returns 400 no_file when neither :avatar nor :signed_id is provided" do
        put "/api/v1/users/#{owner.id}/avatar", headers: as(owner)

        expect(response).to have_http_status(:bad_request)
        expect(json_body["error_code"]).to eq("no_file")
      end
    end

    describe "DELETE /api/v1/users/:id/avatar" do
      it "returns 403 when a member removes another user's avatar" do
        other = create(:user)
        delete "/api/v1/users/#{other.id}/avatar", headers: as(owner)

        expect(response).to have_http_status(:forbidden)
        expect(json_body["error_code"]).to eq("forbidden")
      end
    end

    describe "POST /api/v1/users/:id/avatar_presign" do
      let(:valid_body) do
        { filename: "avatar.png", byte_size: 70, checksum: "dGVzdA==", content_type: "image/png" }
      end

      it "returns 400 parameter_missing when a required field is absent" do
        %i[filename byte_size checksum content_type].each do |missing|
          post_json "/api/v1/users/#{owner.id}/avatar_presign",
                    params: valid_body.except(missing), headers: as(owner)

          expect(response).to have_http_status(:bad_request), "expected 400 when #{missing} missing"
          expect(json_body["error_code"]).to eq("parameter_missing")
        end
      end

      it "returns 403 when a member presigns another user's avatar" do
        other = create(:user)
        post_json "/api/v1/users/#{other.id}/avatar_presign", params: valid_body, headers: as(owner)

        expect(response).to have_http_status(:forbidden)
        expect(json_body["error_code"]).to eq("forbidden")
      end

      it "returns 401 when unauthenticated" do
        post_json "/api/v1/users/#{owner.id}/avatar_presign", params: valid_body

        expect(response).to have_http_status(:unauthorized)
        expect(json_body["error_code"]).to eq("unauthorized")
      end
    end
  end
end
