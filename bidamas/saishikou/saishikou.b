@moduledoc """
saishikou (再試行) — retrying a step that can fail for a moment.

retrying(policy, step) calls step, a zero-parameter function, and returns its
value. When step raises, it is called again after a pause, until it has been
called policy.times times; then the last error is raised unchanged. The
policy is a record: times (how many calls in all; nil retries without end),
wait_ms (the pause before the second call, doubled before each later one)
and, optionally, on (the error kinds worth retrying; any other kind is raised
at once), cap_ms (the longest pause), draw (a zero-parameter function giving
a fraction in 0..1 that spreads each pause over its upper half, so many
callers do not retry in step), and told (called as told(error, n, wait) before
each pause). An error whose data holds retry_after_ms waits at least that long.

    retrying({times: 3, wait_ms: 0}, flaky(2)) #=> 3
"""

@doc """
retrying: call step again under a policy while it fails.

    retrying({times: 3, wait_ms: 0}, flaky(2)) #=> 3
"""
def retrying(policy, step)
  attempt(step, policy, 1)
end

def attempt(step, policy, n)
  outcome = begin
    [:ok, step()]
  rescue e
    [:failed, e]
  end
  if outcome[0] == :ok
    outcome[1]
  else
    e = outcome[1]
    if spent?(policy[:times], n) or not retryable?(e, policy[:on])
      raise(e)
    end
    wait = wait_for(policy, n, e)
    tell(policy[:told], e, n, wait)
    pause(wait)
    attempt(step, policy, n + 1)
  end
end

@doc """
spent?: whether call n was the last a count of times allows; a nil count is never spent.

    spent?(nil, 1_000_000) #=> false
"""
def spent?(times, n)
  times != nil and n >= times
end

def retryable?(e, kinds)
  kinds.nil? or member?(e.kind, kinds)
end

@doc """
delay_ms: the pause after failed call n: wait_ms doubled n - 1 times (at most 40), held at cap_ms, then spread over its upper half by a drawn fraction when draw is given.

    delay_ms({wait_ms: 1000, cap_ms: 300_000}, 4, nil) #=> 8000
"""
def delay_ms(policy, n, fraction)
  base = policy[:wait_ms] or 0
  doubled = base * expt(2, min(n - 1, 40))
  capped = if policy[:cap_ms].nil?
    doubled
  else
    min(doubled, policy[:cap_ms])
  end
  if fraction.nil?
    capped
  else
    floor(capped / 2 + capped / 2 * fraction)
  end
end

@doc """
retry_after_ms: the wait an error asks for through its data's retry_after_ms, or nil.

    retry_after_ms(busy(5)) #=> 5
"""
def retry_after_ms(e)
  data = e.data
  if map?(data)
    data[:retry_after_ms]
  end
end

@doc """
wait_for: the pause before call n + 1: the policy's delay, and at least what the error asks for.

    wait_for({wait_ms: 10}, 1, busy(50)) #=> 50
"""
def wait_for(policy, n, e)
  fraction = if policy[:draw].nil?
    nil
  else
    policy[:draw]()
  end
  own = delay_ms(policy, n, fraction)
  asked = retry_after_ms(e)
  if asked.nil?
    own
  else
    max(own, asked)
  end
end

def tell(told, e, n, wait)
  if told != nil
    told(e, n, wait)
  end
end

def pause(wait)
  if wait > 0
    sleep_ms(wait)
  end
end

def busy(ms)
  raise(:busy, "later", {data: {retry_after_ms: ms}})
rescue e
  e
end

def flaky(failures)
  calls = cell(0)
  fn()
    cell_put(calls, cell_get(calls) + 1)
    if cell_get(calls) <= failures
      raise(:refused, "call #{cell_get(calls)} refused")
    end
    cell_get(calls)
  end
end

test "a step that succeeds is called once"
  assert retrying({times: 3, wait_ms: 0}, () -> 7) == 7
end

test "a step that fails twice succeeds on the third call"
  assert retrying({times: 3, wait_ms: 0}, flaky(2)) == 3
end

test "a step that fails every time raises its last error"
  e = begin
    retrying({times: 2, wait_ms: 0}, flaky(5))
  rescue :refused as e
    e
  end
  assert e.message == "call 2 refused"
end

test "a kind outside on is raised at once"
  e = begin
    retrying({times: 5, wait_ms: 0, on: [:timeout]}, flaky(5))
  rescue :refused as e
    e
  end
  assert e.message == "call 1 refused"
end

test "a nil count retries past any bound until the step succeeds"
  assert retrying({times: nil, wait_ms: 0}, flaky(3000)) == 3001
end

test "spent? holds at the count and never for nil"
  assert spent?(3, 3)
  assert not spent?(3, 2)
  assert not spent?(nil, 1_000_000)
end

test "the delay doubles from wait_ms"
  p = {wait_ms: 1000}
  assert delay_ms(p, 1, nil) == 1000
  assert delay_ms(p, 2, nil) == 2000
  assert delay_ms(p, 5, nil) == 16000
end

test "the delay is held at cap_ms"
  p = {wait_ms: 1000, cap_ms: 300_000}
  assert delay_ms(p, 9, nil) == 256_000
  assert delay_ms(p, 10, nil) == 300_000
  assert delay_ms(p, 60, nil) == 300_000
end

test "a drawn fraction spreads the delay over its upper half"
  p = {wait_ms: 1000}
  assert delay_ms(p, 1, 0) == 500
  assert delay_ms(p, 1, 0.5) == 750
  assert delay_ms(p, 1, 0.999) == 999
end

test "no wait_ms is no delay"
  assert delay_ms({}, 4, nil) == 0
end

test "an error's retry_after_ms raises the wait and never lowers it"
  busy = begin
    raise(:busy, "later", {data: {retry_after_ms: 50}})
  rescue e
    e
  end
  plain = begin
    raise(:busy, "later")
  rescue e
    e
  end
  assert wait_for({wait_ms: 10}, 1, busy) == 50
  assert wait_for({wait_ms: 100}, 1, busy) == 100
  assert wait_for({wait_ms: 10}, 1, plain) == 10
  assert retry_after_ms(plain).nil?
end

test "draw is read for each pause"
  assert wait_for(
    {wait_ms: 1000, draw: () -> 0},
    1,
    begin
      raise(:x, "y")
    rescue e
      e
    end
  ) == 500
end

test "told hears each failure with its call number and wait"
  heard = cell([])
  told = fn(e, n, wait)
    cell_put(heard, append(cell_get(heard), [[e.message, n, wait]]))
  end
  assert retrying({times: 3, wait_ms: 0, told:}, flaky(2)) == 3
  assert cell_get(heard) == [["call 1 refused", 1, 0], ["call 2 refused", 2, 0]]
end
