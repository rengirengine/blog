defmodule Halt do
  @moduledoc """
  Generates the CSS that stops the blog's background animations on post pages.

  The marbles and the Game of Life behind the page move in discrete steps.
  On a post the interval between two steps grows until nothing moves any
  more: screen time t is mapped to animation time s(t) = t - t^2 / (2T),
  whose speed falls from 1 to 0 over T seconds. The marble paths, bounces
  included, are read from style.css.

  The stop ends just before the state in which every other page starts the
  animations, so leaving a post continues the motion forward.

      elixir halt.exs style.css > halt.css

  The output replaces the generated keyframes in the "slow stop" section of
  style.css, and it has to be generated again whenever a marble path or
  timing changes. The marble-halt repository has the same code split into
  modules.
  """

  # Duration of the stop on screen, in seconds.
  @t 2.5
  # The pseudo-elements that carry the Game of Life background.
  @life ":is(.sidebar h2, .title p, .switch .caption)::before"
  # Every other page starts the animations in the same state. The stop ends
  # 1 ms of animation time before that state, so going from a post to another
  # page continues the motion forward.
  @gap 0.001
  # The speed falls linearly from 1 to 0 during @t, which means the stop
  # covers only @t / 2 seconds of the original animation.
  @stop @t / 2
  # Sampling step, in animation time, for the search for state changes.
  @ds 0.0005

  def main([path]), do: path |> File.read!() |> css() |> IO.write()

  def main(_) do
    IO.puts(:stderr, "usage: elixir halt.exs style.css > halt.css")
    System.halt(1)
  end

  @doc "Returns the keyframes and rules of the stop, computed from the contents of style.css."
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

  # The marbles are the rules .marbles i:nth-child(1), (2), ... in style.css.
  # The list ends at the first number without a rule.
  defp marbles(style) do
    Stream.iterate(1, &(&1 + 1))
    |> Enum.take_while(fn n -> Regex.match?(~r/^\.marbles i:nth-child\(#{n}\) \{/m, style) end)
    |> Enum.map(fn n ->
      body = rule(style, ".marbles i:nth-child(#{n})")
      {n, timing("marble-#{n}", body), timing("marble-spin", body)}
    end)
  end

  # Body of the top-level rule for a selector. The pattern is anchored at the
  # start of a line, so the indented copies inside @media blocks do not match.
  defp rule(style, selector) do
    [_, body] = Regex.run(~r/^#{Regex.escape(selector)} \{([^}]*)\}/m, style)
    body
  end

  # {duration, start} of the named animation in an animation shorthand. A
  # negative delay starts the loop part of the way through, so -2s gives a
  # start of 2.0. The start is computed as 0.0 - delay because a delay of 0s
  # would otherwise give -0.0.
  defp timing(name, body) do
    [_, entry] = Regex.run(~r/(?<![\w-])#{Regex.escape(name)} ([^,;]*)/, body)

    case Regex.scan(~r/(-?[\d.]+)s\b/, entry, capture: :all_but_first) do
      [[duration]] -> {number(duration), 0.0}
      [[duration], [delay] | _] -> {number(duration), 0.0 - number(delay)}
    end
  end

  # Keyframes of a marble path as {offset, x, y, steps}, with the offset as a
  # fraction. steps is the n of steps(n) on that keyframe, which applies until
  # the next keyframe, or nil if the keyframe has none.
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

  # CSS numbers may omit the zero before the decimal point: ".5", "-.25".
  defp number("-" <> rest), do: -number(rest)
  defp number("." <> _ = s), do: number("0" <> s)

  defp number(s) do
    {value, _rest} = Float.parse(s)
    value
  end

  # The states

  # Position of a marble at progress p (0 to 1) along its path. Between two
  # keyframes it moves in n equal jumps, like steps(n) in CSS; the 1.0e-9
  # absorbs floating-point error exactly at a step boundary.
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

  # Frame index (0 to n - 1) of a looping steps(n) animation at time v.
  defp step(v, duration, n) do
    x = v / duration
    Integer.mod(floor(n * (x - Float.floor(x)) + 1.0e-9), n)
  end

  # Animation time at moment s of the stop. Over the stop it runs from
  # start - @gap - @t / 2 to start - @gap.
  defp clock(start), do: fn s -> start - @gap - @t / 2 + s end

  defp path_state(keyframes, duration, start) do
    clock = clock(start)

    fn s ->
      a = clock.(s)
      i = floor(a / duration)
      f = (a - i * duration) / duration
      # The marbles use alternate-reverse, so passes with an even index,
      # the first one included, run backwards.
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
      # The fly animation loops every 70 steps (10px each), so step 69 is the
      # same picture as step -1. Steps past the middle are written as
      # negative offsets. The Game of Life itself has four generations,
      # stacked 180px apart in the background image.
      ships = if ships <= 35, do: ships, else: ships - 70
      {10 * ships, -180 * step(life.(s), life_duration, 4)}
    end
  end

  # Slowed time

  # Inverse of s(t) = t - t^2 / (2T): the screen time t at which the stop has
  # covered s seconds of animation.
  defp real_time(s), do: @t - :math.sqrt(max(@t * @t - 2 * @t * s, 0))

  # Walks through the stop in steps of @ds and returns {screen time, state}
  # for every change of state. Each change is located exactly by bisection.
  defp changes(state), do: changes(state, 0.0, [{0.0, state.(0.0)}])

  defp changes(state, s, [{t0, current} | done] = out) when s < @stop do
    s2 = min(s + @ds, @stop)

    out =
      if state.(s2) != current do
        hi = moment(state, current, s, s2, 40)
        t = real_time(hi)

        # A browser cannot show two changes less than 1 ms apart, or any
        # change in the first 17 ms (one frame at 60 Hz), so these are merged
        # and the later state is kept.
        if t - t0 < 0.001 or t < 0.017,
          do: [{t0, state.(hi)} | done],
          else: [{t, state.(hi)} | out]
      else
        out
      end

    changes(state, s2, out)
  end

  defp changes(_state, _s, out), do: Enum.reverse(out)

  # Bisection for the moment the state changes between lo and hi. Forty
  # halvings of @ds leave an error far below a microsecond.
  defp moment(_state, _current, _lo, hi, 0), do: hi

  defp moment(state, current, lo, hi, n) do
    mid = (lo + hi) / 2

    if state.(mid) != current,
      do: moment(state, current, lo, mid, n - 1),
      else: moment(state, current, mid, hi, n - 1)
  end

  # Writing CSS

  # One @keyframes block. The animations run with step-end, so every keyframe
  # holds its state until the next one. If the last change comes before 100%,
  # the final state is repeated there.
  defp emit(name, frames, format) do
    {last_t, last} = List.last(frames)
    lines = for {t, state} <- frames, do: "  #{pct(t)}%{#{format.(state)}}"
    lines = if pct(last_t) == "100", do: lines, else: lines ++ ["  100%{#{format.(last)}}"]
    Enum.join(["@keyframes #{name} {" | lines] ++ ["}"], "\n")
  end

  # Every distinct {period, start} pair among the spinning marbles gets its own
  # keyframes, and the name encodes both numbers.
  defp spin_name({period, start}) do
    suffix = if start == 0, do: "", else: "-#{round_to(start * 100, 0)}"
    "spin-halt-#{round_to(period * 10, 0)}" <> suffix
  end

  # The formatters below write numbers the way the rest of style.css does:
  # no trailing zeros and no zero before the decimal point (.5em, 12.5%).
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

  # Prints T as Python's {:g} format does, which is enough for a constant
  # such as 2.5.
  defp seconds(t) when t == trunc(t), do: Integer.to_string(trunc(t))
  defp seconds(t), do: Float.to_string(t)

  defp trim_zeros(s), do: s |> String.trim_trailing("0") |> String.trim_trailing(".")

  # Rounding and number formatting, compatible with Python

  # x rounded to digits decimal places, or an integer for 0 digits.
  defp round_to(x, 0), do: if(negative?(x), do: -scaled(x, 0), else: scaled(x, 0))

  defp round_to(x, digits) do
    q = scaled(x, digits) / Integer.pow(10, digits)
    if negative?(x), do: -q, else: q
  end

  # x as a string with a fixed number of decimals, like Python's f"{x:.3f}".
  defp fixed(x, digits) do
    q = scaled(x, digits)
    p = Integer.pow(10, digits)
    fraction = q |> rem(p) |> Integer.to_string() |> String.pad_leading(digits, "0")
    if(negative?(x), do: "-", else: "") <> "#{div(q, p)}.#{fraction}"
  end

  # Rounds |x| * 10^digits to an integer, half to even, using the exact value
  # of the float (Float.ratio/1) as Python does.
  defp scaled(x, digits) do
    {num, den} = Float.ratio(abs(x))
    whole = num * Integer.pow(10, digits)
    q = div(whole, den)
    r = rem(whole, den)
    if 2 * r > den or (2 * r == den and rem(q, 2) == 1), do: q + 1, else: q
  end

  # Reads the sign bit, so that -0.0 counts as negative and keeps its minus
  # sign, as it does in Python.
  defp negative?(x) do
    <<sign::1, _::bitstring>> = <<x::float>>
    sign == 1
  end
end

Halt.main(System.argv())
