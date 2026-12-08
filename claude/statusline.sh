#!/usr/bin/env bash
# Claude Code status line - Merino Dark edition (Rex's theme, the GitHub Dark palette)
#
# Powerline blocks, left to right: directory | git branch | model | gauges, where the
# gauges are context window, 5-hour rate limit, and your commits per day.
#
# Colour design: neutral greys carry the hierarchy, with the blocks stepping down into
# the background. One accent, Merino blue, marks the directory. Anything else that is
# coloured is telling you something: a gauge stays grey until it needs you (amber at
# 50%+, red at 80%+), and commits use GitHub's contribution-graph greens.
#
# Reads the status line JSON from stdin. Requires: bash, jq, git, awk.
# Runs on every refresh, so it avoids subshells: helpers set variables instead.

IFS= read -r -d '' input

# Hand the payload to Barista (session panel) when it's checked out; never slows or breaks this line.
barista_bridge=~/Projects/barista/hooks/status_bridge.py
[ -f "$barista_bridge" ] && { printf '%s' "$input" | BARISTA_CLAUDE_PID=$PPID python3 "$barista_bridge" >/dev/null 2>&1 & }

GAUGE_CELLS=10             # width of each braille meter, in cells
SPARK_DAYS=7               # days shown in the commits-per-day chart

# ---- Colour depth -----------------------------------------------------------
# Truecolour gives the exact palette; flip USE_TRUECOLOR=0 to force the 256-colour palette.
USE_TRUECOLOR=1
case "$COLORTERM" in
  ""|truecolor|24bit) ;;                             # explicitly supported, or unknown - assume yes
  *) USE_TRUECOLOR=0 ;;                              # explicitly something lesser
esac

RESET=$'\033[0m'
BOLD=$'\033[1m'
NOT_BOLD=$'\033[22m'

# define_colour NAME R G B C256 -> sets FG_NAME and BG_NAME to the foreground and
# background SGR for that colour (truecolour, or the 256-colour index if not).
define_colour() {
  if [ "$USE_TRUECOLOR" = 1 ]; then
    printf -v "FG_$1" '\033[38;2;%d;%d;%dm' "$2" "$3" "$4"
    printf -v "BG_$1" '\033[48;2;%d;%d;%dm' "$2" "$3" "$4"
  else
    printf -v "FG_$1" '\033[38;5;%dm' "$5"
    printf -v "BG_$1" '\033[48;5;%dm' "$5"
  fi
}

# ---- Merino Dark palette ----------------------------------------------------
define_colour ACCENT     47 129 247   33   # #2f81f7 Merino's accent: the directory block
define_colour SURFACE_1  48  54  61  237   # #30363d branch block
define_colour SURFACE_2  33  38  45  235   # #21262d model block
define_colour SURFACE_3  22  27  34  234   # #161b22 gauges block
define_colour CANVAS     13  17  23  233   # #0d1117 the background: empty meter cells are cut out to it
define_colour WHITE     255 255 255  231   # text on the accent
define_colour TEXT      230 237 243  255   # #e6edf3 primary text
define_colour MUTED     139 148 158  246   # #8b949e secondary text
define_colour SUBTLE    110 118 129  243   # #6e7681 labels
define_colour CALM      177 186 196  250   # #b1bac4 a gauge that's fine
define_colour WARNING   210 153  34  178   # #d29922 a gauge at 50%+
define_colour DANGER    248  81  73  203   # #f85149 a gauge at 80%+
define_colour SUCCESS    63 185  80   71   # #3fb950 commits trending up
# GitHub's contribution-graph greens, shifted up a step so the quietest days still
# read at braille size. Level 0 is a day with no commits.
define_colour COMMITS_0  48  54  61  237
define_colour COMMITS_1   0 109  50   22
define_colour COMMITS_2  38 166  65   34
define_colour COMMITS_3  57 211  83   77
define_colour COMMITS_4 126 231 135  120

# ---- Glyphs -----------------------------------------------------------------
# Braille meter cell, all 8 dots (literal UTF-8 so it works on macOS bash 3.2).
BRAILLE_CELL='⣿'

# Icons and the powerline arrow need a Nerd Font, which iTerm isn't set up with, so
# iTerm gets plain Unicode icons and blocks that butt up against each other.
USE_NERD_FONT=1
[ "$TERM_PROGRAM" = "iTerm.app" ] && USE_NERD_FONT=0
if [ "$USE_NERD_FONT" = 1 ]; then
  DIR_ICON=$'\xef\x81\xbb'     # U+F07B nf-fa-folder
  GIT_ICON=$'\xee\x9c\xa5'     # U+E725 nf-dev-git_branch
  MODEL_ICON=$'\xef\x8b\x9b'   # U+F2DB nf-fa-microchip
  BLOCK_ARROW=$'\xee\x82\xb0'  # U+E0B0 powerline arrow
else
  DIR_ICON='▸'                 # U+25B8
  GIT_ICON='⎇'                 # U+2387
  MODEL_ICON='⬢'               # U+2B22
  BLOCK_ARROW=''
fi

# ---- Parse all fields in a single jq pass -----------------------------------
# Joined on ASCII Unit Separator (0x1f), NOT tab: tab is IFS-whitespace, so read
# would collapse empty fields (null values) and shift every var left.
# The last field is the commit chart's days, oldest first, as local calendar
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

# ---- Directory: the current folder's name only ------------------------------
case "$cwd" in
  "$HOME") dir_name="~" ;;
  /) dir_name="/" ;;
  *) dir_name="${cwd##*/}" ;;
esac

# ---- Git branch (name only) ----------------------------------------------
# symbolic-ref reads .git/HEAD directly - no worktree scan, so it stays fast even
# in huge repos. Detached HEAD falls back to a short SHA; empty if not a repo.
branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --quiet --short HEAD 2>/dev/null)
[ -z "$branch" ] && branch=$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)

# ---- Model display name (drop the parenthetical, e.g. "(1M context)") ----
model="${model% (*}"

# ---- Gauges -------------------------------------------------------------------
# gauge_segment LABEL PERCENT VALUE -> stores the gauge in gauge_text.
# The whole fill is one colour: calm grey while fine, amber at 50%+, red at 80%+.
# Empty cells are cut out in the background colour. The value is primary text
# while fine, and takes the warning colour once it isn't.
gauge_segment() {
  local label="$1" percent="$2" value="$3" state_colour value_colour filled cell
  [ "$percent" -lt 0 ] && percent=0
  [ "$percent" -gt 100 ] && percent=100
  if [ "$percent" -ge 80 ]; then state_colour="$FG_DANGER"
  elif [ "$percent" -ge 50 ]; then state_colour="$FG_WARNING"
  else state_colour="$FG_CALM"; fi
  value_colour="$state_colour"
  [ "$percent" -lt 50 ] && value_colour="$FG_TEXT"
  filled=$(( (percent * GAUGE_CELLS + 50) / 100 ))
  gauge_text="${FG_SUBTLE}${label} ${state_colour}"
  for (( cell=0; cell<GAUGE_CELLS; cell++ )); do
    [ "$cell" -eq "$filled" ] && gauge_text+="$FG_CANVAS"
    gauge_text+="$BRAILLE_CELL"
  done
  gauge_text+=" ${value_colour}${value}"
}

# Compact token count, matching /context (e.g. 74321 -> 74.3k, 74000 -> 74k).
# format_tokens COUNT -> stores it in token_text.
format_tokens() {
  local count="$1" unit="" divisor=1 tenths
  if [ "$count" -ge 1000000 ]; then unit="m"; divisor=1000000
  elif [ "$count" -ge 1000 ]; then unit="k"; divisor=1000; fi
  if [ -z "$unit" ]; then token_text="$count"; return; fi
  tenths=$(( (count * 10 + divisor / 2) / divisor ))
  token_text="$(( tenths / 10 ))"
  [ $(( tenths % 10 )) -ne 0 ] && token_text+=".$(( tenths % 10 ))"
  token_text+="$unit"
}

gauges=()

# Context window. Prefer used_percentage; fall back to 100-remaining, then to tokens/size.
if [ -z "$ctx_used" ] && [ -n "$ctx_rem" ]; then
  ctx_used=$(awk -v r="$ctx_rem" 'BEGIN{printf "%.0f", 100 - r}')
fi
if [ -z "$ctx_used" ] && [ -n "$ctx_tok" ] && [ -n "$ctx_size" ]; then
  ctx_used=$(awk -v u="$ctx_tok" -v s="$ctx_size" 'BEGIN{ if (s+0>0) printf "%.0f", u/s*100 }')
fi
if [ -n "$ctx_used" ]; then
  printf -v ctx_used '%.0f' "$ctx_used"
  # Label with total tokens used (e.g. 74k). Fall back to a percentage when the
  # count isn't positive yet - a fresh session reports 0 tokens, and a bare "0"
  # reads as broken, whereas "0%" reads as a real (empty) measurement.
  if [ -n "$ctx_tok" ] && [ "$ctx_tok" -gt 0 ] 2>/dev/null; then
    format_tokens "$ctx_tok"
  else
    token_text="${ctx_used}%"
  fi
  gauge_segment ctx "$ctx_used" "$token_text"
  gauges+=("$gauge_text")
fi

# 5-hour rate-limit window.
if [ -n "$win_used" ]; then
  printf -v win_used '%.0f' "$win_used"
  gauge_segment 5h "$win_used" "${win_used}%"
  gauges+=("$gauge_text")
fi

# ---- Commits per day -----------------------------------------------------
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
# scaled to the busiest day) in its contribution green, a space between days.
# Today's count follows in bold, then a trend arrow: today vs the average of the
# previous days. Only "up" is coloured; a quieter day isn't a problem.
commits_chart=$(awk -v days="$days" \
    -v level_colours="$FG_COMMITS_0|$FG_COMMITS_1|$FG_COMMITS_2|$FG_COMMITS_3|$FG_COMMITS_4" \
    -v today_style="$FG_TEXT$BOLD" -v not_bold="$NOT_BOLD" -v up="${FG_SUCCESS}▲" -v down="${FG_SUBTLE}▼" '
  { commits_on[$2]++ }
  END {
    k = split(days, day, " ")
    split(level_colours, colour, "|")
    split("⣀ ⣀ ⣤ ⣶ ⣿", glyph, " ")
    max = 0; previous_total = 0
    for (i = 1; i <= k; i++) {
      n[i] = commits_on[day[i]] + 0
      if (n[i] > max) max = n[i]
      if (i < k) previous_total += n[i]
    }
    for (i = 1; i <= k; i++) {
      level = (n[i] == 0) ? 0 : int((n[i] * 4 + max - 1) / max)
      printf "%s%s%s", (i > 1) ? " " : "", colour[level + 1], glyph[level + 1]
    }
    printf "  %s%d%s ", today_style, n[k], not_bold
    printf "%s", (n[k] * (k - 1) >= previous_total) ? up : down
  }' "$cache_file" 2>/dev/null)
[ -n "$commits_chart" ] && gauges+=("${FG_SUBTLE}${SPARK_DAYS}d ${commits_chart}")

# ---- Assemble the blocks ------------------------------------------------------
# Each block is a background colour name, an ink and its text. Blocks are joined by
# a powerline arrow drawn in the left block's colour on the right block's background.
block_colours=(); block_inks=(); block_texts=()
add_block() { block_colours+=("$1"); block_inks+=("$2"); block_texts+=("$3"); }

add_block ACCENT "$FG_WHITE" "${DIR_ICON} ${BOLD}${dir_name}${NOT_BOLD}"
[ -n "$branch" ] && add_block SURFACE_1 "$FG_TEXT" "${GIT_ICON} ${branch}"
[ -n "$model" ] && add_block SURFACE_2 "$FG_MUTED" "${MODEL_ICON} ${model}"
if [ "${#gauges[@]}" -gt 0 ]; then
  gauge_divider=" ${FG_SURFACE_1}│ "
  gauge_block="${gauges[0]}"
  for gauge in "${gauges[@]:1}"; do gauge_block+="${gauge_divider}${gauge}"; done
  add_block SURFACE_3 "" "$gauge_block"
fi

output=""
last_block=$(( ${#block_texts[@]} - 1 ))
for (( block=0; block<=last_block; block++ )); do
  background="BG_${block_colours[$block]}"
  arrow_colour="FG_${block_colours[$block]}"
  output+="${!background}${block_inks[$block]} ${block_texts[$block]} "
  if [ "$block" -lt "$last_block" ]; then
    next_background="BG_${block_colours[$((block + 1))]}"
    output+="${!next_background}${!arrow_colour}${BLOCK_ARROW}"
  else
    output+="${RESET}${!arrow_colour}${BLOCK_ARROW}${RESET}"
  fi
done

printf '%s\n' "$output"
