# Quota validation and display

A read requires exit status zero and a JSON envelope with `status: SUCCESS`
and `command.name: usage`. At least one known group must be present.

| CLI group | IDs | Durations |
| --- | --- | --- |
| `Gemini Models` | `gemini-5h`, `gemini-weekly` | 5 hours, 7 days |
| `Claude and GPT models` | `3p-5h`, `3p-weekly` | 5 hours, 7 days |

Each reported group needs both IDs exactly once. Unknown buckets are ignored.
A duplicate or misplaced known ID, incomplete group or implausible value
rejects the read. Fractions must be finite and between 0 and 1 inclusive.
Active resets accept ISO 8601 with optional fractional seconds. At read time
a reset must lie in the future and within the cycle duration plus 60 seconds.
For full quota, Agy may use the Unix epoch or omit the reset. A missing reset is
normalized to the same no-reset placeholder; partial quota still requires a reset. A fresh five-hour
bucket in this state shows green `Clean Window`. A weekly bucket does too.
Epoch placeholders produce no countdown, pacing or
reset-triggered poll. A concrete future reset shows the countdown at any fraction.

A successful publication replaces the previous snapshot. Absent groups have
no stored values and display **Quota unavailable**, even if the previous
account reported them. Old cache keys and values remain readable.
A group is fresh when its read timestamp is within the last 300 seconds, its
values were valid at that timestamp and its active reset deadlines remain in
the future. When a group's reset expires, that group shows **STALE** with its
last percentages and no pacing. A cache without a read timestamp cannot
establish freshness. Resets never fabricate renewed allowance.

The local timestamp records acceptance of a CLI response. It cannot establish
when the service observed the quota. The CLI's Gemini group refers to agentic
Antigravity usage. The separate Gemini chat allowance is outside this data source.

## Weekly exhaustion and disabled five-hour buckets

When weekly quota is zero, Agy may send the five-hour bucket with
`disabled: true`, any finite fraction in [0, 1] and no applicable reset.
The cache retains the fraction and optional `gemini5hDisabled` or
`claude5hDisabled` flag. The reset is normalized to an empty string and excluded
from scheduling. Older caches decode a missing flag as active. The widget shows
`N/A`, an empty bar and **Weekly limit reached** in the five-hour row. The
weekly bucket remains active with its own reset. Later responses can clear the
disabled flag.

## Pacing calculation

The cycle starts one cycle duration before the reset. During the cycle,
ideal remaining allowance decreases linearly from 1 to 0.
At or before the cycle start it is 1. The indicator rounds
`(actual_remaining - ideal_remaining) * 100` to percentage points.

| Rounded difference | Color |
| --- | --- |
| Above +2 | Green |
| −2 through +2 | Blue |
| Below −2 | Red |

The 25-block quota bar uses green at 50% or above, yellow at 25% or above and
red below 25%. A moved reset can change the pacing value without new usage.
The display aligns percentages and `N/A` in a fixed-width column.
