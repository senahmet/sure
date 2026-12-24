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
ScenariosController (index, show, edit, rename, update, compare, merge, create, destroy)
  → Scenario::Analysis(family, user:, goal_id:)        one per request
      → Scenario::Baseline                              the family's real figures
      → Scenario::Projection (per goal)                 month-by-month balances
      → Scenario::Cashflow (per month)                  income and expense lines
  → views render charts from ScenariosHelper#projection_chart_data,
    Scenario::CashflowChart and Scenario::SankeyData

Settings::ScenariosController (show, update)
  → families.scenario_cashflow_window_months   3, 6 or 12
  → families.scenario_baseline_annual_return   −50 to 100 (% a year)
  → families.scenario_savings_category_ids     top-level categories that are savings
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

Lever kinds: `extra`, `salary`, `earner`, `pause`, `expense`, `loan`,
`purchase`, `cut`, `sell`, `return` and `surplus`.

- A `surplus` lever overrides the baseline's monthly savings with `amount`
  (which may be negative) from `start` to an optional `end`. `Cashflow` adds
  one "Savings override" line of `amount − baseline.monthly_surplus` (income
  when positive, spending when negative), so other levers still stack on top
  and the projection, purchase plan and Sankey all follow it. It is in
  `Lever::SINGLE_KINDS`: a scenario holds at most one (`Scenario#can_add_lever?`,
  validated), the builder disables its button once added, and `merge` keeps
  only the last. Its card shows the baseline savings next to the override.

- `extra` and `expense` take a frequency: `weekly` (52/12 of the amount
  each month), `monthly`, `yearly` (in the start month and every twelve
  months after) or `once`.
- A `loan` pays its amount out in the start month, as an income line, and any
  down payment is spent then. `term` level payments start the month after.
  `rate_period` is `monthly` or `yearly`; loans stored without one are
  yearly. Monthly rates are 0–20 % and yearly rates 0–200 %.
- A `loan` with a `goal_id` buys that goal (a mortgage for a home goal,
  `Lever#funds_goal?`). Its money is not household cash: there is no payout
  income line and no down payment line, since the down payment is the goal's
  own savings. In that goal's projection the full amount counts toward the
  goal in the start month, and the repayments are left out
  (`Cashflow.new(..., goal:)`), because they begin after the purchase. Every
  other goal, the cash-flow chart and the Sankey still see the repayments.
  The goal's target stays the full price.
- A `purchase` buys a goal with a loan once it is affordable: it names the
  goal, a minimum down payment (`down_pct` of the target), the loan's rate,
  `rate_period` and term, and an optional earliest month (`start`).
  `Scenario::Purchase` runs the goal's projection with the scenario's other
  levers (never another purchase) and picks the first month from `start`
  where the goal's savings cover the down payment and the repayment on
  `target − savings` fits the scenario's surplus the month after
  (`Lever#payment_for`). Savings above the minimum borrow less; savings that
  cover the whole target buy without a loan. `Analysis#effective_levers`
  swaps the purchase for the goal-funding `loan` that plan describes (same
  id, starting in the purchase month), so every projection, cash flow and
  Sankey works on ordinary loans. A purchase that is never affordable
  within the horizon drops out. The builder and detail page show the plan
  (`Analysis#purchase_plan`). Adding one means a `FIELDS` entry, an `ICONS` entry,
defaults in `Lever.build`, its effect in `Scenario::Cashflow` (or in
`Scenario::Projection` for rate changes like `return`), the helper copy
(`lever_summary`, `scenario_auto_name`), fields in `_lever_fields.html.erb`,
and locale keys under `scenarios.levers.kinds`.

## The baseline

`Scenario::Baseline` reads the last N full months (the family's window
setting) through `IncomeStatement::CategoryNetting`. Monthly income and
expenses are per-category averages, and net worth and assets come from
`BalanceSheet`. Everything is in the family currency.

Money put aside is savings, not spending. The savings categories (the
family's `scenario_savings_category_ids`, the Investment Contributions
category and the synthetic "Other investments") are left out of both
`expense_categories` and `income_categories`, so `monthly_surplus`, shown
as "Monthly savings", is income minus everything that isn't saving: cash
left over plus purchases such as gold. A `cut` lever can't target a savings
category.

## The projection

For each eligible goal (an active goal with a positive target),
`Scenario::Projection` runs 180 months (`HORIZON_MONTHS`):

```text
balance(m) = balance(m-1) × (1 + r/12) + goal pace + (scenario surplus(m) − baseline surplus)
```

- A goal-funding loan is added to the balance in its start month, before
  the reach check, so the goal is reached once savings plus the loan cover
  the target.
- It starts at the goal's progress, and the target, progress and pace are converted to
  the family currency with `goal.convert_money`.
- `r` is the family's baseline return, or the rate of the last active
  `return` lever in the list.
- Only the *difference* a scenario makes to the monthly surplus moves the
  line, so the baseline line is the goal's own pace. A scenario with no
  levers draws exactly on the baseline.
- `reach` is the first month the balance meets the target, or nil within the
  horizon.
- Nothing after a goal is reached matters. Chart lines stop at their reach
  month (`ScenariosHelper#projection_series`), `x_max_for` ends at the last
  reach, and the cash-flow chart and reference month stay before the
  scenario's reach (`Analysis#months_until_reach`).

`Scenario::Analysis` memoizes results per goal and lever set, and turns two
reach months into a `Delta` (`sooner`, `later`, `same`, `not_reached`,
`newly_reachable`, `out_of_range`).

## Invariants and gotchas

- **Missing references.** A `sell` lever names an account, a `cut` lever names an
  expense category and a goal-funding `loan` or a `purchase` names a goal. When that account
  is no longer an asset, the category has no spending in the window, or the
  goal is no longer eligible (`Baseline#goal`), `Lever#missing_reference?` is true.
  `Analysis#effective_levers` leaves such levers out of every projection,
  cash flow and reference month, and the pages show them with a "left out"
  warning instead of silently counting money that isn't there. Go through
  `effective_levers` rather than `scenario.lever_objects` whenever a number is
  computed.
- **Reference month.** The stats, cash-flow lines and Sankey describe the
  month the latest lever takes lasting effect (`Lever#effect_offset`: its
  start, or the first repayment for a loan), capped at the month before the
  goal is reached (`Analysis#reference_month`). One-offs (a sale, a one-time
  expense, a loan's payout) land in that month only when they fall in it.
- **Sankey ids** start with `scenario_` so the shared `sankey-chart`
  controller doesn't link nodes to transaction filters.
- **Number inputs** use `ScenariosHelper#input_number` (a dot decimal whatever
  the locale), because `<input type="number">` rejects localized values.
- **Live preview** in the builder is the standard auto-submit form: every
  change submits, `update` saves and redirects back to `edit`, and Turbo morphs
  the page. Invalid levers re-render `edit` with 422 and are not saved.
- **Detail actions.** Edit, rename and delete sit in the header's
  `DS::Menu`. Rename opens `rename.html.erb` in the modal frame and submits to
  `update` with `done`, which redirects back to the detail page.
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
