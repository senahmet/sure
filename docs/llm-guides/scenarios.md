# Working with the Scenarios feature

Reference for changes to Scenarios, the "what if" planner reached from the
goals card on the plan page. A scenario is a list of hypothetical changes
(levers) applied on top of the family's real figures, so people can see how a
raise, a loan or a sale would move their goals. Scenarios never write to
accounts, entries or goals.

The feature is a preview: `ScenariosController` and
`Settings::ScenariosController` both run `require_preview_features!`, and the
plan-page button and settings nav entry are wrapped in
`preview_features_enabled?`. See [preview-feature gating](gating-a-preview-feature.md).

## Architecture overview

```text
ScenariosController (index, show, edit, update, compare, merge, create, destroy)
  → Scenario::Analysis(family, user:, goal_id:)        one per request
      → Scenario::Baseline                              the family's real figures
      → Scenario::Projection (per goal)                 month-by-month balances
      → Scenario::Cashflow (per month)                  income and expense lines
  → views render charts from ScenariosHelper#projection_chart_data,
    Scenario::CashflowChart and Scenario::SankeyData

Settings::ScenariosController (show, update)
  → families.scenario_cashflow_window_months   3, 6 or 12
  → families.scenario_baseline_annual_return   −50 to 100 (% a year)
```

## Data model

- `scenarios`: `family_id`, `name` (nil means "name it from the changes"),
  `color` (one of `Scenario::COLORS`) and `levers`, a JSONB array with a
  check constraint that keeps it an array.
- Each lever is a hash with an `id` (8 hex characters), a `kind` and that kind's
  fields from `Scenario::Lever::FIELDS`. `Scenario::Lever` is the only reader
  and writer of that shape. It drops unknown keys and coerces numeric fields,
  so form params can be merged straight in (`Scenario#assign_lever_params`
  only updates ids already on the scenario).
- Months are stored as `"YYYY-MM"` strings and turned into offsets from the
  current month (`Lever.month_offset`). Offset 0 is this month, and a start in
  the past counts from 0.

Lever kinds: `extra`, `salary`, `earner`, `pause`, `expense`, `loan`, `cut`,
`sell` and `return`. Adding one means a `FIELDS` entry, an `ICONS` entry,
defaults in `Lever.build`, its effect in `Scenario::Cashflow` (or in
`Scenario::Projection` for rate changes like `return`), the helper copy
(`lever_summary`, `scenario_auto_name`), fields in `_lever_fields.html.erb`,
and locale keys under `scenarios.levers.kinds`.

## The baseline

`Scenario::Baseline` reads the last N full months (the family's window
setting) through `IncomeStatement::CategoryNetting`. Monthly income and
expenses are per-category averages, and net worth and assets come from
`BalanceSheet`. Everything is in the family currency.

## The projection

For each eligible goal (an active goal with a positive target),
`Scenario::Projection` runs 180 months (`HORIZON_MONTHS`):

```text
balance(m) = balance(m-1) × (1 + r/12) + goal pace + (scenario surplus(m) − baseline surplus)
```

- It starts at the goal's progress, and the target, progress and pace are converted to
  the family currency with `goal.convert_money`.
- `r` is the family's baseline return, or the rate of the last active
  `return` lever in the list.
- Only the *difference* a scenario makes to the monthly surplus moves the
  line, so the baseline line is the goal's own pace. A scenario with no
  levers draws exactly on the baseline.
- `reach` is the first month the balance meets the target, or nil within the
  horizon.

`Scenario::Analysis` memoizes results per goal and lever set, and turns two
reach months into a `Delta` (`sooner`, `later`, `same`, `not_reached`,
`newly_reachable`, `out_of_range`).

## Invariants and gotchas

- **Missing references.** A `sell` lever names an account and a `cut` lever names an
  expense category. When that account is no longer an asset, or the category
  has no spending in the window, `Lever#missing_reference?` is true.
  `Analysis#effective_levers` leaves such levers out of every projection,
  cash flow and reference month, and the pages show them with a "left out"
  warning instead of silently counting money that isn't there. Go through
  `effective_levers` rather than `scenario.lever_objects` whenever a number is
  computed.
- **Reference month.** The stats, cash-flow lines and Sankey describe the
  month the latest lever starts (`Analysis#reference_month`), so every change
  is in effect. One-offs (a sale, a one-time expense, a loan's down payment)
  land in that month only when they start in it.
- **Sankey ids** start with `scenario_` so the shared `sankey-chart`
  controller doesn't link nodes to transaction filters.
- **Number inputs** use `ScenariosHelper#input_number` (a dot decimal whatever
  the locale), because `<input type="number">` rejects localized values.
- **Live preview** in the builder is the standard auto-submit form: every
  change submits, `update` saves and redirects back to `edit`, and Turbo morphs
  the page. Invalid levers re-render `edit` with 422 and are not saved.
- **Merge** copies every lever from the selected scenarios into a new one with
  fresh lever ids. The originals stay untouched.

## Tests

- `test/models/scenario/lever_test.rb`, `projection_test.rb` and
  `analysis_test.rb` cover the maths with a stubbed baseline.
- `test/controllers/scenarios_controller_test.rb` and
  `test/controllers/settings/scenarios_controller_test.rb` cover gating,
  tenancy and the builder's submit buttons.
- `test/system/scenarios_test.rb` covers select mode, compare and merge, the
  goal menu, and chart labels at phone width.
