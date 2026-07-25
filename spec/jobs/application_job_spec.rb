require "rails_helper"

# ApplicationJob wires up the global retry/discard/report policy. These throwaway jobs raise
# on demand so each policy can be exercised in isolation. The key regression: a catch-all
# rescue_from must NOT shadow retry_on/discard_on — it once did (rescue_from matches
# most-recently-registered first), so deadlocks never retried and deserialization errors
# never discarded. The old spec only raised a generic StandardError and missed it.
RSpec.describe ApplicationJob do
  before do
    stub_const("DeadlockJob", Class.new(described_class) do
      def perform = raise ActiveRecord::Deadlocked, "deadlock detected"
    end)
    stub_const("DeserializeJob", Class.new(described_class) do
      # DeserializationError#initialize takes no args (it wraps the in-flight $!), so raise
      # it from within a rescue to give it a cause.
      def perform
        raise ActiveRecord::RecordNotFound, "record gone"
      rescue ActiveRecord::RecordNotFound
        raise ActiveJob::DeserializationError
      end
    end)
    stub_const("BoomJob", Class.new(described_class) do
      def perform = raise StandardError, "boom"
    end)
  end

  describe "ActiveRecord::Deadlocked" do
    it "is retried (re-enqueued), not failed permanently" do
      # A retryable error re-enqueues rather than propagating. If rescue_from shadows
      # retry_on, perform_now re-raises here and the example fails — which was the bug.
      expect { DeadlockJob.perform_now }.not_to raise_error
      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["job_class"]).to eq("DeadlockJob")
    end
  end

  describe "ActiveJob::DeserializationError" do
    it "is discarded — not retried, not raised" do
      expect { DeserializeJob.perform_now }.not_to raise_error
      expect(enqueued_jobs).to be_empty
    end
  end

  describe "generic StandardError" do
    it "is reported (logged) and re-raised" do
      allow(Rails.logger).to receive(:error)

      expect { BoomJob.perform_now }.to raise_error(StandardError, "boom")

      expect(Rails.logger).to have_received(:error).with(/BoomJob — StandardError: boom/)
    end
  end
end
