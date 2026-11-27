# Dialyzer exceptions (task 029). One entry per file and warning type,
# never a pattern. Each is a false positive of the OTP 28 opaque check
# against Elixir's MapSet / Gettext-generated code, not a code defect:
# elixir-lang/elixir#14837. Re-checked on Elixir 1.20.5 / OTP 28.5.0.8
# (task 032): the lens.ex entry became stale and was removed.
# Owner: Igor. Review by: 2027-05-21.
# Review trigger: any Elixir or OTP upgrade. `mix dialyzer` runs with
# --list-unused-filters, so an entry the upgrade makes stale fails the
# gate and must be removed.
[
  # Gettext.Plural.plural/2 in the backend's generated plural clauses
  # (ru/uk x default/errors: four identical warnings).
  {"lib/sponte_web/gettext.ex", :call_without_opaque},
  # MapSet.to_list/1 and MapSet.member?/2 in components/2 and reach/3.
  {"lib/sponte_web/live/overview_graph.ex", :call_without_opaque},
  # reach/3 called with a MapSet accumulator.
  {"lib/sponte_web/live/overview_graph.ex", :call_with_opaque}
]
