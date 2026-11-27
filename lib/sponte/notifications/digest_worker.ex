defmodule Sponte.Notifications.DigestWorker do
  @moduledoc """
  Daily cron job (08:00 in the instance zone, `INSTANCE_TIME_ZONE` —
  one hour for everyone, not a user setting; task 040): the observers' summary of their watched tasks.
  """

  use Oban.Worker, queue: :notifications

  @impl Oban.Worker
  def perform(_job) do
    Sponte.Notifications.deliver_digest()
  end
end
