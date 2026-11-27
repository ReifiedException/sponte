defmodule Sponte.Circles.Projector do
  @moduledoc """
  Applies a circle event to the circle projections. Called only from
  `Sponte.Circles.Journal.append/5`, inside the same transaction as
  the event write — projections cannot diverge from the journal.
  """

  import Ecto.Query

  alias Sponte.Circles.{CircleProjection, Event, MembershipProjection}
  alias Sponte.Repo

  def apply_event(%Event{type: "circle_created"} = e) do
    Repo.insert!(%CircleProjection{
      circle_id: e.circle_id,
      name: e.payload["name"],
      description: e.payload["description"],
      holder_id: e.actor_id,
      created_at: e.occurred_at
    })

    :ok
  end

  def apply_event(%Event{type: "circle_invited"} = e) do
    ensure_circle!(e.circle_id)

    Repo.insert!(%MembershipProjection{
      invitation_id: e.payload["invitation_id"],
      circle_id: e.circle_id,
      user_id: e.payload["invitee_id"],
      state: "pending",
      invited_at: e.occurred_at
    })

    :ok
  end

  def apply_event(%Event{type: "circle_invitation_accepted"} = e) do
    update_membership!(e, state: "member", resolved_at: e.occurred_at)
  end

  def apply_event(%Event{type: "circle_invitation_declined"} = e) do
    update_membership!(e, state: "declined", resolved_at: e.occurred_at)
  end

  # Leaving extinguishes the membership — non-monotonic by design.
  def apply_event(%Event{type: "circle_left"} = e) do
    update_membership!(e, state: "left", resolved_at: e.occurred_at)
  end

  defp ensure_circle!(circle_id) do
    unless Repo.exists?(from(c in CircleProjection, where: c.circle_id == ^circle_id)) do
      Repo.rollback(:circle_not_found)
    end

    :ok
  end

  defp update_membership!(%Event{} = e, changes) do
    {count, _} =
      from(m in MembershipProjection,
        where: m.invitation_id == ^e.payload["invitation_id"] and m.circle_id == ^e.circle_id
      )
      |> Repo.update_all(set: changes)

    if count == 0, do: Repo.rollback(:invitation_not_found)
    :ok
  end
end
