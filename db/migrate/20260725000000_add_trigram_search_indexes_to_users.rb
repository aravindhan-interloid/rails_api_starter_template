class AddTrigramSearchIndexesToUsers < ActiveRecord::Migration[8.1]
  # Trigram GIN indexes make ILIKE '%term%' search (UserQuery#apply_search) index-backed.
  # DISABLED by default — premature on small tables (they slow writes for no read benefit).
  # Enable when the users table is large: set ENABLE_TRIGRAM_SEARCH_INDEX=true and re-run
  # db:migrate. Until then this migration is a no-op and leaves the schema untouched.
  disable_ddl_transaction! # CONCURRENTLY cannot run inside a transaction

  def up
    return unless ENV["ENABLE_TRIGRAM_SEARCH_INDEX"] == "true"

    enable_extension "pg_trgm" unless extension_enabled?("pg_trgm")
    %i[email first_name last_name].each do |col|
      add_index :users, col, using: :gin, opclass: :gin_trgm_ops,
                algorithm: :concurrently, name: "index_users_on_#{col}_trgm",
                if_not_exists: true
    end
  end

  def down
    %i[email first_name last_name].each do |col|
      remove_index :users, name: "index_users_on_#{col}_trgm", if_exists: true
    end
  end
end
