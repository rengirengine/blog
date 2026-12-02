defmodule Halt do
  @moduledoc """
  The keyframes that bring the marbles and the Game of Life to a stop on a post.

  The page's animations are stepped (the marbles jump about 15 times a
  second, the Game of Life ticks 5 times a second). To stop them the way a
  GIF slows down, time itself is slowed: real time t is mapped to
  s(t) = t - t^2 / (2T), whose speed falls from 1 to 0 over T seconds, so
  the steps arrive further and further apart and then stop. The paths are
  the marbles' own paths, bounces included, read from style.css.

  The stop covers the stretch just before the moment every other page starts
  its animations at. A post leaves everything one frame short of where the
  next page begins, so leaving a post carries on forward instead of jumping
  back. Timings are read from the running animations in style.css, so run
  this again after changing them.

  Usage: elixir halt.exs style.css > halt.css
  then put halt.css in place of the "slow stop" section of style.css.
  """

  # seconds from full speed to standstill
  @t 2.5
  # the Game of Life's rule in style.css
  @life ":is(.sidebar h2, .title p, .switch .caption)::before"
  # the stop ends this long before the other pages start
  @gap 0.001
  # halt time covered by the stop, and the step its changes are looked for in
  @stop @t / 2
  @ds 0.0005

  def main([path]), do: path |> File.read!() |> css() |> IO.write()

  def main(_) do
    IO.puts(:stderr, "usage: elixir halt.exs style.css > halt.css")
    System.halt(1)
  end

  @doc "The replacement for the \"slow stop\" section of style.css."
  def css(style) do
    marbles = marbles(style)
    spins = marbles |> Enum.map(fn {_n, _path, spin} -> spin end) |> Enum.uniq() |> Enum.sort()
    names = Map.new(spins, &{&1, spin_name(&1)})
    life_rule = rule(style, @life)

    paths =
      for {n, {duration, start}, _spin} <- marbles do
        frames = changes(path_state(keyframes(style, "marble-#{n}"), duration, start))
        emit("marble-#{n}-halt", frames, fn {x, y} -> "translate:#{em(x)} #{em(y)}" end)
      end

    spin_blocks =
      for {period, start} = spin <- spins do
        emit(names[spin], changes(spin_state(period, start)), fn
          0 -> "background-position-x:0"
          step -> "background-position-x:#{-step}em"
        end)
      end

    life =
      emit("life-halt", changes(life_state(timing("life", life_rule), timing("fly", life_rule))), fn
        {x, y} -> "background-position:#{px(x)} #{px(y)},0 #{px(y)}"
      end)

    rules =
      for {n, _path, spin} <- marbles do
        "  :root:has(.post-head) .marbles i:nth-child(#{n}) {\n" <>
          "    animation: marble-#{n}-halt #{seconds(@t)}s step-end forwards,\n" <>
          "               #{names[spin]} #{seconds(@t)}s step-end forwards;\n  }"
      end

    [
      Enum.join(paths ++ spin_blocks ++ [life], "\n\n"),
      "\n\n@media (prefers-reduced-motion: no-preference) {\n",
      "  :root:has(.post-head) #{@life} {\n",
      "    animation: life-halt #{seconds(@t)}s step-end forwards;\n  }\n\n",
      Enum.join(rules, "\n\n"),
      "\n}\n"
    ]
  end

  # Reading style.css

  # {n, path timing, spin timing} for each marble rule, n = 1, 2, ...
  defp marbles(style) do
    Stream.iterate(1, &(&1 + 1))
    |> Enum.take_while(fn n -> Regex.match?(~r/^\.marbles i:nth-child\(#{n}\) \{/m, style) end)
    |> Enum.map(fn n ->
      body = rule(style, ".marbles i:nth-child(#{n})")
      {n, timing("marble-#{n}", body), timing("marble-spin", body)}
    end)
  end

  # The body of the top-level rule for selector (not the indented ones).
  defp rule(style, selector) do
    [_, body] = Regex.run(~r/^#{Regex.escape(selector)} \{([^}]*)\}/m, style)
    body
  end

  # Duration and start time of the animation called name in a rule body. The
  # start is how far into the animation a page begins: minus the delay
  # (0.0 - delay rather than -delay, so that no delay is never -0.0).
  defp timing(name, body) do
    [_, entry] = Regex.run(~r/(?<![\w-])#{Regex.escape(name)} ([^,;]*)/, body)

    case Regex.scan(~r/(-?[\d.]+)s\b/, entry, capture: :all_but_first) do
      [[duration]] -> {number(duration), 0.0}
      [[duration], [delay] | _] -> {number(duration), 0.0 - number(delay)}
    end
  end

  # [{offset, x, y, steps}] of a marble's path; steps is nil on the last one.
  defp keyframes(style, name) do
    [_, body] = Regex.run(~r/@keyframes #{Regex.escape(name)} \{(.*?)\n\}/s, style)
    frame = ~r/([\d.]+)%\{translate:([-\d.]+)em ([-\d.]+)em(?:;animation-timing-function:steps\((\d+)\))?\}/

    for [_, offset, x, y | steps] <- Regex.scan(frame, body) do
      steps =
        case steps do
          [n] when n != "" -> String.to_integer(n)
          _ -> nil
        end

      {number(offset) / 100, number(x), number(y), steps}
    end
  end

  # CSS numbers can leave out the 0 before the point: ".5", "-.25".
  defp number("-" <> rest), do: -number(rest)
  defp number("." <> _ = s), do: number("0" <> s)

  defp number(s) do
    {value, _rest} = Float.parse(s)
    value
  end

  # The states

  # Position on a path at progress p, with each interval's steps().
  defp at([{o0, x0, y0, n}, {o1, x1, y1, _} = next | rest], p) do
    if o0 <= p and p < o1 do
      q = (p - o0) / (o1 - o0)
      e = floor(n * q + 1.0e-9) / n
      {round_to(x0 + (x1 - x0) * e, 2), round_to(y0 + (y1 - y0) * e, 2)}
    else
      at([next | rest], p)
    end
  end

  defp at([{_offset, x, y, _steps}], _p), do: {x, y}

  # Which of n steps a looping animation shows at time v.
  defp step(v, duration, n) do
    x = v / duration
    Integer.mod(floor(n * (x - Float.floor(x)) + 1.0e-9), n)
  end

  # Animation time at halt time s, for an animation that pages start at start.
  defp clock(start), do: fn s -> start - @gap - @t / 2 + s end

  defp path_state(keyframes, duration, start) do
    clock = clock(start)

    fn s ->
      a = clock.(s)
      i = floor(a / duration)
      f = (a - i * duration) / duration
      # alternate-reverse: even runs go back
      at(keyframes, if(rem(i, 2) == 0, do: 1 - f, else: f))
    end
  end

  defp spin_state(period, start) do
    clock = clock(start)
    fn s -> step(clock.(s), period, 8) end
  end

  defp life_state({life_duration, life_start}, {fly_duration, fly_start}) do
    life = clock(life_start)
    fly = clock(fly_start)

    fn s ->
      ships = step(fly.(s), fly_duration, 70)
      # the tile repeats every 700px
      ships = if ships <= 35, do: ships, else: ships - 70
      {10 * ships, -180 * step(life.(s), life_duration, 4)}
    end
  end

  # Slowed time

  defp real_time(s), do: @t - :math.sqrt(max(@t * @t - 2 * @t * s, 0))

  # [{real time, state}] for the start and every change until standstill.
  defp changes(state), do: changes(state, 0.0, [{0.0, state.(0.0)}])

  defp changes(state, s, [{t0, current} | done] = out) when s < @stop do
    s2 = min(s + @ds, @stop)

    out =
      if state.(s2) != current do
        hi = moment(state, current, s, s2, 40)
        t = real_time(hi)

        # same moment, or before the first paint
        if t - t0 < 0.001 or t < 0.017,
          do: [{t0, state.(hi)} | done],
          else: [{t, state.(hi)} | out]
      else
        out
      end

    changes(state, s2, out)
  end

  defp changes(_state, _s, out), do: Enum.reverse(out)

  # Bisection for the exact moment the state stops being current.
  defp moment(_state, _current, _lo, hi, 0), do: hi

  defp moment(state, current, lo, hi, n) do
    mid = (lo + hi) / 2

    if state.(mid) != current,
      do: moment(state, current, lo, mid, n - 1),
      else: moment(state, current, mid, hi, n - 1)
  end

  # Writing CSS

  defp emit(name, frames, format) do
    {last_t, last} = List.last(frames)
    lines = for {t, state} <- frames, do: "  #{pct(t)}%{#{format.(state)}}"
    lines = if pct(last_t) == "100", do: lines, else: lines ++ ["  100%{#{format.(last)}}"]
    Enum.join(["@keyframes #{name} {" | lines] ++ ["}"], "\n")
  end

  defp spin_name({period, start}) do
    suffix = if start == 0, do: "", else: "-#{round_to(start * 100, 0)}"
    "spin-halt-#{round_to(period * 10, 0)}" <> suffix
  end

  defp pct(t) do
    case trim_zeros(fixed(t / @t * 100, 3)) do
      "0." <> rest -> "." <> rest
      v -> v
    end
  end

  defp em(v) do
    s =
      case v |> fixed(2) |> trim_zeros() do
        "-0." <> rest -> "-." <> rest
        "0." <> rest -> "." <> rest
        s -> s
      end

    if s in ["", "-"], do: "0em", else: s <> "em"
  end

  defp px(0), do: "0"
  defp px(v), do: "#{v}px"

  # T as Python's {:g} prints it (enough for a constant like 2.5).
  defp seconds(t) when t == trunc(t), do: Integer.to_string(trunc(t))
  defp seconds(t), do: Float.to_string(t)

  defp trim_zeros(s), do: s |> String.trim_trailing("0") |> String.trim_trailing(".")

  # Rounding as Python does it: ties to even, on the float's exact value.

  # x rounded to digits decimals; an integer for 0 digits.
  defp round_to(x, 0), do: if(negative?(x), do: -scaled(x, 0), else: scaled(x, 0))

  defp round_to(x, digits) do
    q = scaled(x, digits) / Integer.pow(10, digits)
    if negative?(x), do: -q, else: q
  end

  # x with a fixed number of decimals, like Python's f"{x:.3f}".
  defp fixed(x, digits) do
    q = scaled(x, digits)
    p = Integer.pow(10, digits)
    fraction = q |> rem(p) |> Integer.to_string() |> String.pad_leading(digits, "0")
    if(negative?(x), do: "-", else: "") <> "#{div(q, p)}.#{fraction}"
  end

  # |x| * 10^digits rounded to the nearest integer, ties to even.
  defp scaled(x, digits) do
    {num, den} = Float.ratio(abs(x))
    whole = num * Integer.pow(10, digits)
    q = div(whole, den)
    r = rem(whole, den)
    if 2 * r > den or (2 * r == den and rem(q, 2) == 1), do: q + 1, else: q
  end

  # The sign bit, so that -0.0 counts as negative.
  defp negative?(x) do
    <<sign::1, _::bitstring>> = <<x::float>>
    sign == 1
  end
end

Halt.main(System.argv())
