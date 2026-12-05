t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
limit = 10_000_000
is_comp = Array.new(limit + 1, 0)
i = 2
while i * i <= limit
  if is_comp[i] == 0
    j = i * i
    while j <= limit
      is_comp[j] = 1
      j += i
    end
  end
  i += 1
end
cnt = 0
k = 2
while k <= limit
  cnt += 1 if is_comp[k] == 0
  k += 1
end
ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0
printf("Ruby sieve(10M): count=%d time_ms=%.3f\n", cnt, ms)
