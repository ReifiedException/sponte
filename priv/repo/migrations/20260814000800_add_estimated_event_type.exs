defmodule Sponte.Repo.Migrations.AddEstimatedEventType do
  use Ecto.Migration

  # The 23 concept types plus `estimated` (task 017, docs/estimates.md —
  # a recorded extension of the concept). Altering an existing CHECK is
  # an explicit up/down migration per policy §3.6.
  @old_types ~w(
    task_created title_changed description_changed
    participation_joined participation_left role_changed
    invited invite_accepted invite_declined invite_redirected
    waiting waiting_resolved
    noted_time time_corrected
    commented content_revised content_redacted
    scope_extended
    linked unlinked
    completed reopened
    archived
  )

  @new_types @old_types ++ ~w(estimated)

  def up do
    drop constraint(:events, :type_must_be_known)
    create constraint(:events, :type_must_be_known, check: "type IN (#{types_sql(@new_types)})")
  end

  def down do
    drop constraint(:events, :type_must_be_known)
    create constraint(:events, :type_must_be_known, check: "type IN (#{types_sql(@old_types)})")
  end

  defp types_sql(types), do: Enum.map_join(types, ", ", &"'#{&1}'")
end
