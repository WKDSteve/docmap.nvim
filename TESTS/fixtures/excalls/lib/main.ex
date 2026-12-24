defmodule Acme.Main do
  alias Acme.Util
  alias Acme.Text, as: T
  alias Acme.{Math}
  import Acme.Imports, only: [shout: 1]

  defmodule Inner do
    def go(n), do: deep(n)
    defp deep(n), do: n
  end

  @spec run(integer()) :: integer()
  def run(n) when is_integer(n) do
    n |> helper() |> Util.up()
    T.pad(n)
    Math.double(n)
    shout(n)
    whisper(n)
    __MODULE__.helper(n)
    Inner.go(n)
    captured = &Util.up/1
    captured.(n)
    IO.puts(n)
    n |> finish
  end

  defp helper(n), do: Util.up(n)

  def finish(n), do: Acme.Main.Inner.go(n)
end
