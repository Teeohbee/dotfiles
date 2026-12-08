#!/usr/bin/env bash
# Claude Code status line - Monokai Pro edition
#
# Segments (in order): working dir | git branch | model | context gauge | 5h window gauge | commits per day
# Reads the status line JSON from stdin. Requires: bash, jq, git, awk.
# Runs on every refresh, so it avoids subshells: helpers set variables, and each
# drawn segment is a single awk call.

IFS= read -r -d '' input

# Hand the payload to Barista (session panel) when it's checked out; never slows or breaks this line.
barista_bridge=~/Projects/barista/hooks/status_bridge.py
[ -f "$barista_bridge" ] && { printf '%s' "$input" | BARISTA_CLAUDE_PID=$PPID python3 "$barista_bridge" >/dev/null 2>&1 & }

GAUGE_CELLS=10             # width of each braille meter, in cells
SPARK_DAYS=7               # days shown in the commits-per-day segment

# ---- Colour depth -----------------------------------------------------------
# Truecolour gives the exact palette; flip USE_TRUECOLOR=0 to force the 256-colour palette.
USE_TRUECOLOR=1
case "$COLORTERM" in
  ""|truecolor|24bit) ;;                             # explicitly supported, or unknown - assume yes
  *) USE_TRUECOLOR=0 ;;                              # explicitly something lesser
esac

RESET=$'\033[0m'
DIM=$'\033[2m'
BOLD=$'\033[1m'

# set_foreground NAME R G B C256 -> stores the foreground SGR in NAME
# (truecolour, or the 256-colour index if not).
set_foreground() {
  if [ "$USE_TRUECOLOR" = 1 ]; then
    printf -v "$1" '\033[38;2;%d;%d;%dm' "$2" "$3" "$4"
  else
    printf -v "$1" '\033[38;5;%dm' "$5"
  fi
}

# ---- Monokai Pro palette ---------------------------------------------------
set_foreground CYAN    120 220 232  117   # working directory
set_foreground GREEN   169 220 118  150   # low usage (256-colour gauges)
set_foreground AMBER   255 216 102  221   # mid usage (256-colour gauges)
set_foreground RED     255  97 136  204   # high usage (256-colour gauges)
set_foreground PURPLE  171 157 242  141   # model
set_foreground GIT_FG  120 190 130  108   # git branch - softer sage, easier on the eye
set_foreground SEPC    114 112 114  243   # separator

# Gradient stops: "r0 g0 b0  r1 g1 b1  r2 g2 b2" (low / mid / high).
GRADIENT_CONTEXT="120 220 232  171 157 242  255 97 136"   # cyan -> purple -> red
GRADIENT_USAGE="169 220 118  255 216 102  255 97 136"     # green -> yellow -> red
GRADIENT_SYNTHWAVE="170 95 255   255 70 180  255 155 70"  # electric violet -> hot pink -> sunset orange

# ---- Glyphs -----------------------------------------------------------------
# Braille meter cell, all 8 dots (literal UTF-8 so it works on macOS bash 3.2).
# Filled and empty cells are the same glyph; the empty track is drawn dim.
BRAILLE_CELL='⣿'

# Icons. Nerd Font versions need a patched font, which iTerm isn't set up with,
# so iTerm gets plain Unicode instead of tofu boxes.
USE_NERD_FONT=1
[ "$TERM_PROGRAM" = "iTerm.app" ] && USE_NERD_FONT=0
if [ "$USE_NERD_FONT" = 1 ]; then
  GIT_ICON=$'\xee\x9c\xa5'     # U+E725 nf-dev-git_branch
  MODEL_ICON=$'\xef\x8b\x9b'   # U+F2DB nf-fa-microchip
else
  GIT_ICON='⎇'                 # U+2387
  MODEL_ICON='⬢'               # U+2B22
fi

# ---- Shared awk helpers, prepended to each awk program ------------------------
AWK_HELPERS='
# Truecolour SGR for a fraction (0-1) along a three-stop gradient string.
function gradient_sgr(fraction, stops,    c, t, r, g, b) {
  split(stops, c)
  if (fraction < 0) fraction = 0
  if (fraction > 1) fraction = 1
  if (fraction < 0.5) { t = fraction / 0.5;         r = c[1] + (c[4] - c[1]) * t; g = c[2] + (c[5] - c[2]) * t; b = c[3] + (c[6] - c[3]) * t }
  else                { t = (fraction - 0.5) / 0.5; r = c[4] + (c[7] - c[4]) * t; g = c[5] + (c[8] - c[5]) * t; b = c[6] + (c[9] - c[6]) * t }
  return sprintf("\033[38;2;%d;%d;%dm", r, g, b)
}

# Compact token count, matching /context (e.g. 74000 -> 74k, 1200 -> 1.2k).
function format_tokens(count,    text) {
  if (count >= 1000000)   { text = sprintf("%.1f", count / 1000000); sub(/\.0$/, "", text); return text "m" }
  else if (count >= 1000) { text = sprintf("%.1f", count / 1000);    sub(/\.0$/, "", text); return text "k" }
  return sprintf("%d", count)
}
'

# gauge_segment LABEL PERCENT GRADIENT [TOKENS] -> stores the segment in gauge_text.
# Draws the dim label, a braille meter and the value: TOKENS when positive (e.g. 74k),
# otherwise the percentage. A fresh session reports 0 tokens, and a bare "0" reads as
# broken, whereas "0%" reads as a real (empty) measurement.
# Truecolour: each filled cell fades along the gradient by its position (btop-style),
# so the leading edge's colour signals how full it is; the track is a dim rail.
# 256-colour: one threshold colour (green / amber / red at 50 / 80) for meter and value.
gauge_segment() {
  gauge_text=$(awk -v label="$1" -v percent="$2" -v stops="$3" -v tokens="${4:-0}" \
      -v cells="$GAUGE_CELLS" -v cell="$BRAILLE_CELL" -v truecolor="$USE_TRUECOLOR" \
      -v green="$GREEN" -v amber="$AMBER" -v red="$RED" -v reset="$RESET" -v dim="$DIM" \
      "$AWK_HELPERS"'
    BEGIN {
      fill_percent = percent
      if (fill_percent < 0) fill_percent = 0
      if (fill_percent > 100) fill_percent = 100
      printf "%s%s%s ", dim, label, reset
      if (truecolor == 1) {
        filled = int(fill_percent / 100 * cells + 0.5)
        for (i = 0; i < cells; i++) {
          if (i < filled) printf "%s%s", gradient_sgr((cells > 1) ? i / (cells - 1) : 0, stops), cell
          else            printf "\033[38;2;64;62;65m%s", cell
        }
        value_colour = gradient_sgr(percent / 100, stops)
      } else {
        filled = sprintf("%.0f", fill_percent / 100 * cells) + 0
        value_colour = (percent >= 80) ? red : (percent >= 50) ? amber : green
        printf "%s", value_colour
        for (i = 0; i < cells; i++) {
          if (i == filled) printf "%s%s", reset, dim
          printf "%s", cell
        }
      }
      value = (tokens + 0 > 0) ? format_tokens(tokens) : percent "%"
      printf "%s %s%s%s", reset, value_colour, value, reset
    }')
}

# ---- Parse all fields in a single jq pass -----------------------------------
# Joined on ASCII Unit Separator (0x1f), NOT tab: tab is IFS-whitespace, so read
# would collapse empty fields (null values) and shift every var left.
# The last field is the commit segment's days, oldest first, as local calendar
# dates; stepping the day field at noon and letting mktime normalise it keeps
# month ends and DST changes right.
IFS=$'\x1f' read -r cwd model ctx_used ctx_rem ctx_tok ctx_size win_used days < <(
  jq -r --argjson day_count "$SPARK_DAYS" '[
    .cwd,
    .model.display_name,
    .context_window.used_percentage,
    .context_window.remaining_percentage,
    .context_window.total_input_tokens,
    .context_window.context_window_size,
    .rate_limits.five_hour.used_percentage,
    ((now | localtime) as $today
      | [range($day_count - 1; -1; -1) as $days_ago
          | $today | .[2] -= $days_ago | .[3] = 12 | mktime | strftime("%Y-%m-%d")]
      | join(" "))
  ] | map(if . == null then "" else tostring end) | join("\u001f")' <<< "$input"
)
[ -z "$cwd" ] && cwd="$PWD"

# ---- 1. Working directory (shortened) ---------------------------------------
dir_display="$cwd"
case "$dir_display" in
  "$HOME") dir_display="~" ;;
  "$HOME"/*) dir_display="~${dir_display#"$HOME"}" ;;
esac

IFS='/' read -r -a dir_parts <<< "$dir_display"
part_count=${#dir_parts[@]}
if [ "$part_count" -gt 3 ]; then
  dir_display=".../${dir_parts[$((part_count-2))]}/${dir_parts[$((part_count-1))]}"
fi

# Dim the parent path, brighten (+bold) the current dir so the eye lands on it.
leaf="${dir_display##*/}"
parent="${dir_display%/*}"
if [ "$parent" = "$dir_display" ]; then
  dir_segment="${CYAN}${BOLD}${dir_display}${RESET}"                                   # no slash - all leaf
else
  dir_segment="${DIM}${CYAN}${parent}/${RESET}${CYAN}${BOLD}${leaf}${RESET}"
fi

# ---- 2. Git branch (name only) ----------------------------------------------
# symbolic-ref reads .git/HEAD directly - no worktree scan, so it stays fast even
# in huge repos. Detached HEAD falls back to a short SHA; empty if not a repo.
git_segment=""
branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --quiet --short HEAD 2>/dev/null)
[ -z "$branch" ] && branch=$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)
[ -n "$branch" ] && git_segment="${GIT_FG}${GIT_ICON} ${branch}${RESET}"

# ---- 3. Model display name (drop the parenthetical, e.g. "(1M context)") ----
model="${model% (*}"
model_segment=""
[ -n "$model" ] && model_segment="${PURPLE}${MODEL_ICON} ${model}${RESET}"

# ---- 4. Context window usage gauge ------------------------------------------
# Prefer used_percentage; fall back to 100-remaining, then to tokens/size.
if [ -z "$ctx_used" ] && [ -n "$ctx_rem" ]; then
  ctx_used=$(awk -v r="$ctx_rem" 'BEGIN{printf "%.0f", 100 - r}')
fi
if [ -z "$ctx_used" ] && [ -n "$ctx_tok" ] && [ -n "$ctx_size" ]; then
  ctx_used=$(awk -v u="$ctx_tok" -v s="$ctx_size" 'BEGIN{ if (s+0>0) printf "%.0f", u/s*100 }')
fi

context_segment=""
if [ -n "$ctx_used" ]; then
  printf -v ctx_used '%.0f' "$ctx_used"
  gauge_segment CTX "$ctx_used" "$GRADIENT_CONTEXT" "$ctx_tok"
  context_segment="$gauge_text"
fi

# ---- 5. 5-hour rate-limit window usage gauge --------------------------------
window_segment=""
if [ -n "$win_used" ]; then
  printf -v win_used '%.0f' "$win_used"
  gauge_segment 5H "$win_used" "$GRADIENT_USAGE"
  window_segment="$gauge_text"
fi

# ---- 6. Commits per day -----------------------------------------------------
# Your pushed, non-merge commits, one count per day for the last SPARK_DAYS days,
# oldest first (today last), scaled to the busiest day. Counts every repo by default;
# set STATUSLINE_COMMITS_ORG (e.g. in ~/.claude/settings.json "env") to limit it to
# one GitHub org, and STATUSLINE_COMMITS_REPOS to where your clones live.
# Approximates Pluralsight Flow by unioning two sources, de-duplicated by SHA:
#   - GitHub commit search: every repo you can see, but default branches only
#   - remote-tracking refs of clones in SPARK_REPOS: pushed feature branches
# The cache is a ledger of "sha date" lines that only drops entries older than the
# window, so commits survive branch deletion and squash merges (as in Flow). It
# refreshes in the background every 10 min; renders only read it.
SPARK_ORG="${STATUSLINE_COMMITS_ORG:-}"
SPARK_REPOS="${STATUSLINE_COMMITS_REPOS:-$HOME/Projects}"
commits_segment=""
cache_dir="${TMPDIR:-/tmp}/claude-statusline"
cache_file="$cache_dir/commits-${SPARK_ORG:-all}"

spark_refresh() {
  local since="$1" login git_dir repo tmp="$cache_file.$$"
  {
    [ -f "$cache_file" ] && cat "$cache_file"
    login=$(gh api user -q .login) &&
      gh search commits --author="$login" ${SPARK_ORG:+--owner="$SPARK_ORG"} --author-date=">=$since" --merge=false \
        --limit 1000 --json sha,commit -q '.[] | "\(.sha) \(.commit.author.date[:10])"'
    for git_dir in "$SPARK_REPOS"/*/.git; do
      repo="${git_dir%/.git}"
      [ -z "$SPARK_ORG" ] || git -C "$repo" remote get-url origin 2>/dev/null | grep -q "[:/]$SPARK_ORG/" || continue
      git -C "$repo" --no-optional-locks log --remotes --no-merges --author="$(git -C "$repo" config user.email)" \
        --since="$since 00:00" --format='%H %ad' --date=format:%Y-%m-%d
    done
  } 2>/dev/null | awk -v since="$since" '$2 >= since && !seen[$1]++' > "$tmp" && mv "$tmp" "$cache_file"
}

if [ -z "$(find "$cache_file" -mmin -10 2>/dev/null)" ]; then
  mkdir -p "$cache_dir" && touch "$cache_file"   # bump mtime so concurrent renders don't refetch
  spark_refresh "${days:0:10}" >/dev/null 2>&1 &
fi

# Count the cache's commits per day, then draw each day as a braille bar (4 heights,
# scaled to the busiest day) and its count, coloured along the synthwave gradient;
# zero days sit dim. Today's count is bold, followed by a trend arrow: today vs the
# average of the previous days.
daily=$(awk -v days="$days" -v stops="$GRADIENT_SYNTHWAVE" -v truecolor="$USE_TRUECOLOR" "$AWK_HELPERS"'
  { commits_on[$2]++ }
  END {
    k = split(days, day, " ")
    split("⣀ ⣤ ⣶ ⣿", glyph, " ")
    max = 0; previous_total = 0
    for (i = 1; i <= k; i++) {
      n[i] = commits_on[day[i]] + 0
      if (n[i] > max) max = n[i]
      if (i < k) previous_total += n[i]
    }
    for (i = 1; i <= k; i++) {
      if (i > 1) printf " "
      bold = (i == k) ? "\033[1m" : ""
      if (n[i] == 0) {
        if (truecolor == 1) printf "\033[38;2;100;98;101m%s\033[0m\033[2m%s0\033[0m", glyph[1], bold
        else                printf "\033[38;5;241m%s\033[0m\033[2m%s0\033[0m", glyph[1], bold
        continue
      }
      level = int((n[i] * 4 + max - 1) / max)
      if (truecolor == 1) printf "%s%s\033[0m%s%d\033[0m", gradient_sgr(n[i] / max, stops), glyph[level], bold, n[i]
      else                printf "\033[38;5;97m%s\033[0m%s%d\033[0m", glyph[level], bold, n[i]
    }
    if (k > 1) {
      if (n[k] * (k - 1) >= previous_total) printf " \033[38;2;169;220;118m▲\033[0m"
      else                                  printf " \033[38;2;255;97;136m▼\033[0m"
    }
  }' "$cache_file" 2>/dev/null)

if [ -n "$daily" ]; then
  # Superscript day-count label (7 -> ⁷ᴰ), quieter than the numbers it labels.
  supers=(⁰ ¹ ² ³ ⁴ ⁵ ⁶ ⁷ ⁸ ⁹); spark_label=""
  for (( i=0; i<${#SPARK_DAYS}; i++ )); do spark_label="$spark_label${supers[${SPARK_DAYS:$i:1}]}"; done
  commits_segment="${DIM}${spark_label}ᴰ${RESET} ${daily}"
fi

# ---- Assemble ---------------------------------------------------------------
sep="${DIM}${SEPC} ╱ ${RESET}"
output="$dir_segment"
for segment in "$git_segment" "$model_segment" "$context_segment" "$window_segment" "$commits_segment"; do
  [ -n "$segment" ] && output="${output}${sep}${segment}"
done

printf '%s\n' "$output"
