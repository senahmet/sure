# Databases that ran CreateScenarios under its old number, 20261201120000,
# have that version recorded, so they skip upstream's
# AddTransactionsSyncStartDateToMercuryAccounts, which uses the same number.
# Add its column where it is missing; elsewhere this does nothing.
#
# This migration was first numbered 20261217090000, which upstream's
# AddRequiresUpdateAtToMercuryItems later took too. Databases that ran it under
# that number skip upstream's migration, so its column is ensured here as well.
class EnsureMercuryAccountsTransactionsSyncStartDate < ActiveRecord::Migration[8.1]
  def up
    add_column :mercury_accounts, :transactions_sync_start_date, :date, if_not_exists: true
    add_column :mercury_items, :requires_update_at, :datetime, if_not_exists: true
  end

  # The columns belong to upstream's migrations, so rolling this back leaves them.
  def down
  end
end
