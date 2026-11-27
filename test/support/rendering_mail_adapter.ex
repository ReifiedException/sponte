defmodule Sponte.RenderingMailAdapter do
  @moduledoc """
  The test mailer adapter: renders every email the way the production
  SMTP adapter does, then hands it to `Swoosh.Adapters.Test`.

  `Swoosh.Adapters.Test` never renders, so an address Swoosh cannot
  encode (task 038 — `:idna.utf8_to_ascii/1` exits on it) would pass
  every test and exit only in production. Rendering here makes such an
  email fail in tests exactly where it would fail there.

  `Swoosh.Adapters.SMTP.Helpers` is internal to Swoosh; if it moves,
  this module stops compiling — loudly, which is the point.
  """

  use Swoosh.Adapter

  alias Swoosh.Adapters.SMTP.Helpers, as: SMTPRendering
  alias Swoosh.Adapters.Test, as: TestAdapter

  @impl Swoosh.Adapter
  def deliver(email, config) do
    _mime = SMTPRendering.body(email, config)
    TestAdapter.deliver(email, config)
  end
end
