# Databases that ran CreateScenarios under its old number, 20261201120000,
# have that version recorded, so they skip upstream's
# AddTransactionsSyncStartDateToMercuryAccounts, which uses the same number.
# Add its column where it is missing; elsewhere this does nothing.
class EnsureMercuryAccountsTransactionsSyncStartDate < ActiveRecord::Migration[8.1]
  def up
    add_column :mercury_accounts, :transactions_sync_start_date, :date, if_not_exists: true
  end

  # The column belongs to upstream's migration, so rolling this back leaves it.
  def down
  end
end
