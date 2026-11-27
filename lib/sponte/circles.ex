defmodule Sponte.Circles do
  @moduledoc """
  Circles — a voluntary association around a holder (task 022,
  docs/org-lens.md "Круги"). This context is both the command layer
  (the single door for actions by people, mirroring
  `Sponte.Coordination`) and the reading layer for circles; the web
  layer never calls `Sponte.Circles.Journal` directly.

  This slice is the entity and the membership only. What membership
  will grant the holder — the lens over members' presence and the
  reasoned entry into their tasks — comes in later tasks; the consent
  taken at acceptance already covers that full grant, so the informed
  consent is not devalued retroactively when the lens switches on.

  Semantics (fixed in docs/org-lens.md):

    * anyone creates a circle; the creator is its holder — for good
      (transfer of holding is an open fork, not decided here);
    * membership is only by the holder's invitation plus the invitee's
      acceptance: accept / decline / leave. No one-sided inclusion
      (that would be assignment), and no redirecting — unlike task
      invitations, only the holder calls people into a circle;
    * membership is non-monotonic: leaving extinguishes it. A
      re-invitation after declined or left is allowed — a new
      invitation with its own fate;
    * visibility is involvement-derived, like tasks: the holder,
      members, and everyone ever invited in any fate — declined and
      left included ("they were called, they knew"). A member sees the
      holder and the full roster with fates — the circle of visibility
      is always visible, turned on itself. To an uninvolved person a
      circle is indistinguishable from a missing one;
    * circles do not touch task visibility: `Sponte.Board.Visibility`
      knows nothing about them.

  Commands return `{:ok, event}`, `{:error, :not_allowed}`,
  `{:error, :version_conflict}` (retries are the caller's decision) or
  a specific soft error (`:already_in_circle`, `:already_invited`,
  `:invitation_not_found`). Permission checks read projections before
  the journal transaction; the read-then-append race is closed by
  optimistic concurrency on `(circle_id, version)`.
  """

  import Ecto.Query

  alias Sponte.Accounts.{Scope, User}
  alias Sponte.Circles.{CircleProjection, Journal, MembershipProjection}
  alias Sponte.Repo

  # -- Commands --------------------------------------------------------------

  @doc """
  Creates a circle: free, ad hoc, no admin — the creator becomes the
  holder by being the actor of `circle_created`. `attrs` is
  `%{name, description}`; both are free, unattested text.
  """
  def create_circle(%Scope{user: %User{id: user_id}}, attrs) when is_map(attrs) do
    Journal.append(actor(user_id), Journal.new_id(), 0, "circle_created", attrs)
  end

  @doc """
  Invites a person into the circle. Only the holder — calling into a
  circle is not delegable, unlike task invitations. A person already
  in the circle or holding an unanswered invitation cannot be invited
  again (noise); a person who declined or left can — a new invitation
  with its own fate.
  """
  def invite(%Scope{user: %User{id: user_id}}, circle_id, expected_version, invitee_id) do
    with {:ok, circle} <- held_circle(circle_id, user_id),
         :ok <- ensure_invitable(circle, invitee_id) do
      Journal.append(actor(user_id), circle_id, expected_version, "circle_invited", %{
        invitation_id: Journal.new_id(),
        invitee_id: invitee_id
      })
    end
  end

  @doc """
  Accepts a circle invitation — the informed consent to the full
  grant (the dialog wording lives at the UI boundary; the journal
  records the act). Only the invitee, only while pending.
  """
  def accept_invitation(%Scope{user: %User{id: user_id}}, invitation_id, expected_version) do
    with {:ok, inv} <- pending_invitation_for(invitation_id, user_id) do
      Journal.append(
        actor(user_id),
        inv.circle_id,
        expected_version,
        "circle_invitation_accepted",
        %{invitation_id: invitation_id}
      )
    end
  end

  @doc "Declines a circle invitation. Only the invitee, only while pending."
  def decline_invitation(%Scope{user: %User{id: user_id}}, invitation_id, expected_version) do
    with {:ok, inv} <- pending_invitation_for(invitation_id, user_id) do
      Journal.append(
        actor(user_id),
        inv.circle_id,
        expected_version,
        "circle_invitation_declined",
        %{invitation_id: invitation_id}
      )
    end
  end

  @doc """
  Leaves the circle: extinguishes the membership (and, once the lens
  exists, the lens with it — awareness of the circle stays). Only a
  current member.
  """
  def leave(%Scope{user: %User{id: user_id}}, circle_id, expected_version) do
    case membership(circle_id, user_id, "member") do
      %MembershipProjection{} = m ->
        Journal.append(actor(user_id), circle_id, expected_version, "circle_left", %{
          invitation_id: m.invitation_id
        })

      nil ->
        {:error, :not_allowed}
    end
  end

  # -- Reading ---------------------------------------------------------------

  @doc """
  The circle ids visible to the scope's user, as a composable query:
  held circles plus every circle with a membership row of theirs in
  any fate — declined and left included. Same shape as
  `Sponte.Board.Visibility.visible_task_ids/1`, deliberately separate:
  circles never affect task visibility.
  """
  def visible_circle_ids(%Scope{user: %User{id: user_id}}) do
    held =
      from(c in CircleProjection, where: c.holder_id == ^user_id, select: c.circle_id)

    called =
      from(m in MembershipProjection, where: m.user_id == ^user_id, select: m.circle_id)

    union(held, ^called)
  end

  @doc "Does the scope's user see this circle? One query."
  def visible?(%Scope{} = scope, circle_id) do
    from(v in subquery(visible_circle_ids(scope)), where: v.circle_id == ^circle_id)
    |> Repo.exists?()
  end

  @doc """
  Names for a batch of circles: `%{circle_id => name}` — the circle
  twin of `Sponte.Board.task_titles/2`, for the task history's
  "by right of the circle" rows (024). Invisible circles are absent:
  the grounds of an entry render as a fact without a name, and an
  invisible circle stays indistinguishable from a missing one.
  """
  def circle_names(%Scope{} = scope, circle_ids) when is_list(circle_ids) do
    fetch_names(scope, Enum.uniq(circle_ids))
  end

  defp fetch_names(_scope, []), do: %{}

  defp fetch_names(scope, circle_ids) do
    from(c in CircleProjection,
      where:
        c.circle_id in ^circle_ids and
          c.circle_id in subquery(visible_circle_ids(scope)),
      select: {c.circle_id, c.name}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  One circle with its full roster, or `nil` when the circle is missing
  or invisible to the viewer — indistinguishable, like `/tasks/:id`.
  Returns `%{circle, memberships}`; memberships carry every fate, by
  invite time — the roster with fates is what every involved person
  sees, holder and members alike (symmetry: the circle of visibility
  is always visible).
  """
  def circle_view(%Scope{} = scope, circle_id) do
    with true <- visible?(scope, circle_id),
         %CircleProjection{} = circle <- Repo.get(CircleProjection, circle_id) do
      %{circle: circle, memberships: roster(circle_id)}
    else
      _ -> nil
    end
  end

  @doc """
  The circles page in one call:

    * `held` — circles the user holds, each `%{circle, memberships}`
      with the full roster (fates included), newest circle first;
    * `member_of` — circles where the user currently is a member, same
      shape, newest membership first;
    * `invitations` — pending invitations to the user:
      `%{invitation_id, circle, invited_at}`, oldest first — like the
      board's "Asked to join".

  Everything derives from the user's own holdings and membership rows,
  so the page is scoped by construction.
  """
  def for_user(%Scope{user: %User{id: user_id}} = scope) do
    held =
      from(c in CircleProjection,
        where: c.holder_id == ^user_id,
        order_by: [desc: c.created_at]
      )
      |> Repo.all()
      |> Enum.map(&%{circle: &1, memberships: roster(&1.circle_id)})

    member_of =
      from(m in MembershipProjection,
        join: c in CircleProjection,
        on: c.circle_id == m.circle_id,
        where: m.user_id == ^user_id and m.state == "member",
        order_by: [desc: m.resolved_at],
        select: c
      )
      |> Repo.all()
      |> Enum.map(&%{circle: &1, memberships: roster(&1.circle_id)})

    %{held: held, member_of: member_of, invitations: pending_invitations(scope), scope: scope}
  end

  @doc """
  Pending circle invitations to the user, oldest first:
  `%{invitation_id, circle, invited_at}`. The circles page renders
  them with the consent dialog; the personal board only counts them
  for its indicator line — answering happens where the roster is
  visible, never on the board.
  """
  def pending_invitations(%Scope{user: %User{id: user_id}}) do
    from(m in MembershipProjection,
      join: c in CircleProjection,
      on: c.circle_id == m.circle_id,
      where: m.user_id == ^user_id and m.state == "pending",
      order_by: m.invited_at,
      select: {m, c}
    )
    |> Repo.all()
    |> Enum.map(fn {m, c} ->
      %{invitation_id: m.invitation_id, circle: c, invited_at: m.invited_at}
    end)
  end

  @doc """
  People the holder can invite into the circle: everyone except the
  holder, current members and pending invitees. Declined and left
  people stay on the list — they may be called again. Ordered by email
  for a stable list; like task invite candidates, deliberately not
  filtered by any visibility — inviting is how the circle grows.
  """
  def invite_candidates(%Scope{}, circle_id) do
    excluded =
      from(m in MembershipProjection,
        where: m.circle_id == ^circle_id and m.state in ["pending", "member"],
        select: m.user_id
      )

    holder =
      from(c in CircleProjection, where: c.circle_id == ^circle_id, select: c.holder_id)

    from(u in User,
      where: u.id not in subquery(excluded) and u.id not in subquery(holder),
      order_by: u.email
    )
    |> Repo.all()
  end

  # -- Internals -------------------------------------------------------------

  defp actor(user_id), do: %{actor_id: user_id, actor_kind: "user"}

  defp roster(circle_id) do
    from(m in MembershipProjection,
      where: m.circle_id == ^circle_id,
      order_by: m.invited_at
    )
    |> Repo.all()
  end

  defp held_circle(circle_id, user_id) do
    case Repo.get(CircleProjection, circle_id) do
      %CircleProjection{holder_id: ^user_id} = circle -> {:ok, circle}
      %CircleProjection{} -> {:error, :not_allowed}
      nil -> {:error, :circle_not_found}
    end
  end

  # The holder cannot be invited (they already see everything and the
  # lens has nothing to grant them over themselves); a pending or
  # member row makes a new invitation noise. Declined and left rows do
  # not block — a re-invitation is a new row with its own fate.
  defp ensure_invitable(%CircleProjection{holder_id: holder_id}, invitee_id)
       when invitee_id == holder_id,
       do: {:error, :not_allowed}

  defp ensure_invitable(%CircleProjection{circle_id: circle_id}, invitee_id) do
    blocking =
      from(m in MembershipProjection,
        where:
          m.circle_id == ^circle_id and m.user_id == ^invitee_id and
            m.state in ["pending", "member"],
        select: m.state
      )
      |> Repo.all()

    cond do
      "member" in blocking -> {:error, :already_in_circle}
      "pending" in blocking -> {:error, :already_invited}
      true -> :ok
    end
  end

  defp membership(circle_id, user_id, state) do
    query =
      from(m in MembershipProjection,
        where: m.circle_id == ^circle_id and m.user_id == ^user_id
      )

    query = from(m in query, where: m.state == ^state)

    Repo.one(from(m in query, order_by: [desc: m.invited_at], limit: 1))
  end

  defp pending_invitation_for(invitation_id, user_id) do
    case Repo.get(MembershipProjection, invitation_id) do
      nil -> {:error, :invitation_not_found}
      %MembershipProjection{user_id: ^user_id, state: "pending"} = m -> {:ok, m}
      %MembershipProjection{} -> {:error, :not_allowed}
    end
  end
end
