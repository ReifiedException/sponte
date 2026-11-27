defmodule Sponte.Board.Visibility do
  @moduledoc """
  Involvement-derived visibility (docs/visibility.md, task 020).

  A person sees a task iff the journal holds a fact connecting them to
  it — there is no field anyone fills in, no access lists, no flags:

    * a participation, current or former (`left_at` does not matter);
    * an invitation in any fate — pending, accepted, declined or
      redirected: they were called, they knew of the task. The
      `redirected_to` column is matched as well as `invitee_id`,
      although a redirect also spawns its own invitation row;
    * a `waiting` event naming them (`on: "person"`, `ref` = the user):
      "waiting on Maryna" must make the task visible to Maryna, or
      "they wait for you" cannot work. The event is the source, not
      the projection — a resolved wait clears `waiting_on`, but
      involvement is irreversible, so visibility must survive it.

  No connecting fact — the task does not exist for the person: an
  invisible task is indistinguishable from a missing one. Facts are
  never erased, so visibility only grows; narrowing the circle is a
  new linked task, not a revocation.

  The rule lives entirely on the read side: no event types, no
  projection fields, no migrations. System consumers (the notification
  router — part of the server) bypass it by design; every viewer read
  in `Sponte.Board` and the viewer variant of `Sponte.Journal` applies
  it.
  """

  import Ecto.Query

  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Journal.{Event, InvitationProjection, ParticipationProjection}
  alias Sponte.Repo

  @doc """
  The task ids visible to the scope's user, as a composable query for
  semi-joins: `where: t.task_id in subquery(Visibility.visible_task_ids(scope))`.
  """
  def visible_task_ids(%Scope{user: %User{id: user_id}}) do
    participant =
      from(p in ParticipationProjection, where: p.user_id == ^user_id, select: p.task_id)

    invited =
      from(i in InvitationProjection,
        where: i.invitee_id == ^user_id or i.redirected_to == ^user_id,
        select: i.task_id
      )

    awaited =
      from(e in Event,
        where:
          e.type == "waiting" and fragment("? ->> 'on'", e.payload) == "person" and
            fragment("? ->> 'ref'", e.payload) == ^user_id,
        select: e.task_id
      )

    participant |> union(^invited) |> union(^awaited)
  end

  @doc "Does the scope's user see this task? One query."
  def visible?(%Scope{} = scope, task_id) do
    from(v in subquery(visible_task_ids(scope)), where: v.task_id == ^task_id)
    |> Repo.exists?()
  end
end
