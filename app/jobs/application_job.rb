class ApplicationJob < ActiveJob::Base
  # retry_on/discard_on are built on rescue_from, and rescue_from matches
  # MOST-RECENTLY-REGISTERED FIRST. So the catch-all rescue_from(StandardError) must be
  # registered BEFORE retry_on/discard_on — otherwise it intercepts Deadlocked /
  # DeserializationError first and silently defeats both (deadlocks never retry, deserialize
  # errors never discard). Verified by spec/jobs/application_job_spec.rb.
  #
  # Reporting also lives inside the retry callback (only after retries are exhausted) so a
  # transient, ultimately-successful deadlock isn't reported as a failure.
  rescue_from(StandardError) do |error|
    self.class.report_job_error(self, error)
    raise error
  end

  # Transient DB contention is worth retrying.
  retry_on ActiveRecord::Deadlocked, wait: :polynomially_longer, attempts: 3 do |job, error|
    job.class.report_job_error(job, error)
  end

  # A job referencing a deleted record never will deserialize, so discard it rather than
  # retry forever.
  discard_on ActiveJob::DeserializationError do |job, error|
    Rails.logger.warn("Discarding #{job.class.name}: #{error.class} — #{error.message}")
  end

  # Public so the retry_on/discard_on callbacks (which run with the job, not the class, as
  # self) can reach it via an explicit receiver. Not part of the job's public API.
  def self.report_job_error(job, error)
    Rails.logger.error("Job failed: #{job.class.name} — #{error.class}: #{error.message}")
    NewRelic::Agent.notice_error(error) if defined?(::NewRelic)
  end
end
