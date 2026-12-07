function _wait4port() {
  if [ -z "$1" ]; then
    echo "Wait for port to listen"
    echo "Usage: _wait4port <port>"
    return 1
  fi

  local port="$1"
  echo "Waiting for ${port}..."
  until nc -z localhost "$port" >/dev/null 2>&1; do
    sleep 1
  done
  echo "Port is up!"
}

function _freePort() {
  if [ -z "$1" ]; then
    echo "Kill whatever is listening on a port"
    echo "Usage: _freePort <port>"
    return 1
  fi

  local port="$1"
  local pids
  pids=$(lsof -ti tcp:"$port" -sTCP:LISTEN 2>/dev/null)
  [[ -z "$pids" ]] && return 0

  echo "Freeing port ${port} (${pids//$'\n'/ })..."
  kill $=pids 2>/dev/null
  sleep 1
  pids=$(lsof -ti tcp:"$port" -sTCP:LISTEN 2>/dev/null)
  [[ -n "$pids" ]] && kill -9 $=pids 2>/dev/null
  return 0
}

function v_set_thumb() {
  if [[ -z "$1" || -z "$2" ]]; then
    echo "Usage: v_set_thumb <time> <input>"
    return 1
  fi

  local time="$1"
  local input="$2"
  local backup="$input.bak"

  ffmpeg -ss "$time" -i "$input" \
    -frames:v 1 -q:v 5 -y out.jpg || return 1

  if [[ -f "$backup" ]]; then
    rm -f "$input"
  else
    mv "$input" "$backup" || return 1
  fi

  ffmpeg -i "$backup" -i out.jpg \
    -map 0 -map 1:v:0 \
    -c copy -c:v:1 mjpeg \
    -disposition:v:1 attached_pic \
    -metadata:s:v:1 title=Cover \
    -y "$input" || {
      rm -f "$input"
      mv "$backup" "$input"
      rm -f out.jpg
      return 1
    }

  rm -f out.jpg
}

function v_trim_start() {
  if [ -z "$3" ]; then
    echo "Usage: $0 <time_sec> <input> <out>"
  else
    ffmpeg -ss "$1" -i "$2" -map 0 -c copy "$3"
  fi
}

function v_trim_end() {
  if [ -z "$3" ]; then
    echo "Usage: $0 <time> <input> <out>"
  else
    ffmpeg -to "$1" -i "$2" -map 0 -c copy "$3"
  fi
}

function v_replace_audio() {
  if [ -z "$3" ]; then
    echo "Usage: $0 <input> <audio> <output> <offset>"
  else
    local input="$1"
    local audio="$2"
    local output="${3:-output.mp4}"
    local offset="${4}"
    local common_args=(-i "$input")

    if [ -n "$offset" ]; then
        common_args=("${common_args[@]}" -itsoffset "$offset" -i "$audio")
    else
        common_args=("${common_args[@]}" -i "$audio")
    fi
    common_args=("${common_args[@]}" -c:v copy -c:a aac -map 0:v:0 -map 1:a:0)

    ffmpeg "${common_args[@]}" "$output"
  fi
}

function v_encode() {
  if [ -z "$2" ]; then
    echo "Usage: $0 <input> <out> <q>"
  else
    local input="$1"
    local output="$2"
    local quality="${3:-20}"
    ffmpeg -init_hw_device vaapi=va:/dev/dri/renderD128 -filter_hw_device va \
           -i "$input" -vf 'format=nv12,hwupload' \
           -c:v hevc_vaapi -rc_mode CQP -qp "$quality" -profile:v main \
           -map 0:v:0 -map 0:a:0 -c:a copy \
           -movflags +faststart "$output"
  fi
           # -c:a aac -b:a 256k -movflags +faststart "$output"
}

function v_encode_max() {
    if [ -z "$1" ] || [ -z "$2" ]; then
        echo "Usage: v_encode_max <input> <output> [quality_qp]"
    else
        local input="$1"
        local output="$2"
        local quality="${3:-24}"

        # good -filter_complex '[0:v:0]scale=-2:720,format=nv12,hwupload=extra_hw_frames=64[vmain]' \
        # -t 120 \
    ffmpeg -y \
        -init_hw_device vaapi=va:/dev/dri/renderD128 \
        -filter_hw_device va \
        -i "$input" \
        -filter_complex '[0:v:0]scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,format=nv12,hwupload=extra_hw_frames=64[vmain]' \
        -map '[vmain]' \
        -map '0:v:1?' \
        -map '0:a:0?' \
        -c:v:0 hevc_vaapi \
        -rc_mode CQP \
        -qp "$quality" \
        -bf 4 \
        -profile:v:0 main \
        -c:v:1 copy \
        -af 'loudnorm=I=-16:LRA=11:TP=-1.5' \
        -c:a aac -b:a 128k \
        -movflags +faststart \
        "$output"
    fi
}

function v_encode_max_all() {
    local quality="${1:-24}"

    for f in *.mp4; do
        [[ -f "$f" ]] || continue
        local out="${f%.mp4}_v2.mp4"
        [[ -e "$out" ]] && continue

        v_encode_max "$f" "$out" "$quality"
    done
}

v_fps_detect() {
    if [[ -z "$1" ]]; then
        echo "Usage: fpsdetect <video>"
        return 1
    fi

    local f="$1"

    echo "=== Video information ==="
    ffprobe -v error -select_streams v:0 \
        -show_entries stream=width,height,r_frame_rate,avg_frame_rate \
        -of default=noprint_wrappers=1 "$f"

    echo
    echo "=== Duplicate-frame analysis ==="

    local total
    total=$(ffprobe -v error -select_streams v:0 \
        -count_frames \
        -show_entries stream=nb_read_frames \
        -of csv=p=0 "$f")

    local unique
    unique=$(ffmpeg -hide_banner -loglevel info \
        -i "$f" \
        -vf "mpdecimate" \
        -an -f null - 2>&1 |
        grep -oE 'frame=[[:space:]]*[0-9]+' |
        tail -1 |
        grep -oE '[0-9]+' )

    echo "Captured frames : $total"
    echo "Non-duplicate   : $unique"

    if [[ -n "$total" && -n "$unique" && "$total" -gt 0 ]]; then
        awk -v t="$total" -v u="$unique" '
        BEGIN {
            printf "Unique ratio    : %.2f%%\n", (u/t)*100

            r=u/t

            if (r > 0.93)
                print "Likely source   : 60 FPS"
            else if (r > 0.78)
                print "Likely source   : 50 FPS"
            else if (r > 0.48)
                print "Likely source   : 30 FPS"
            else if (r > 0.38)
                print "Likely source   : 24/25 FPS"
            else
                print "Likely source   : mixed/VFR or needs deeper analysis"
        }'
    fi
}

function v_record() {
    local output="${1:-output.mp4}"

    ffmpeg -vaapi_device /dev/dri/renderD128 \
    -f x11grab -video_size 1920x1080 -framerate 60 -i :0.0 \
    -f pulse -i default.monitor \
    -vf "format=nv12,hwupload" \
    -c:v hevc_vaapi -rc_mode CQP -qp 25 -profile:v main \
    -bsf:v hevc_metadata=crop_bottom=8 \
    -fps_mode vfr \
    -c:a aac -b:a 192k "$output"
}

function v_encode_all() {
  local q="$1"
  for f in *.mkv; do
    [[ -e "$f" ]] || continue
     [[ -f "${f:r}.mp4" ]] || v_encode "$f" "${f:r}.mp4" "$q"
  done
}

function v_info() {
  local path="${1:-.}"

  if [[ -f "$path" ]]; then
    codec=$(/usr/bin/ffprobe -v error -select_streams v:0 -show_entries stream=codec_name \
            -of default=noprint_wrappers=1:nokey=1 "$path" 2>/dev/null)
    size=$(/usr/bin/ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$path" 2>/dev/null)
    printf "%-50s %s %-10s\n" "$path" "${codec:-unknown}" "$size"
  elif [[ -d "$path" ]]; then
    /usr/bin/find "$path" -maxdepth 1 -type f \( -iname "*.mp4" -o -iname "*.mkv" -o -iname "*.avi" -o -iname "*.mov" -o -iname "*.flv" -o -iname "*.webm" \) | /usr/bin/sort | while read -r file; do
      codec=$(/usr/bin/ffprobe -v error -select_streams v:0 -show_entries stream=codec_name \
              -of default=noprint_wrappers=1:nokey=1 "$file" 2>/dev/null)
      size=$(/usr/bin/ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$path" 2>/dev/null)
      printf "%-50s %s %-10s\n" "$file" "${codec:-unknown}" "$size"
    done
  else
    echo "Error: '$path' is not a valid file or directory." >&2
    return 1
  fi
}

function v_fix_avi() {
  if [ -z "$1" ]; then
    echo "Usage: $0 <input> <out>"
  else
    local out=${2:-output.mp4}
    local base_name="${1:t:r}"
    local unpacked="/tmp/unpacked_${base_name}.avi"
    ffmpeg -i "$1" -c:v copy -bsf:v mpeg4_unpack_bframes -c:a copy "$unpacked"
    ffmpeg -i "$unpacked" -ar 44100 -acodec aac -b:a 128k -vcodec copy "$out"
    rm "$unpacked"
  fi
}

function v_convert_avis() {
  if [ -z "$1" ]; then
    echo "Usage: $0 <input-dir> <out-dir> <quality>"
  else
    local input_dir="$1"
    local output_dir="$2"
    local quality="${3:-23}"
    local total_files=$(find "$input_dir" -type f -name "*.avi" | wc -l)

    if [[ $total_files -eq 0 ]]; then
      echo "No AVI files found in '$input_dir'."
      return 1
    fi

    local counter=1

    mkdir -p "$output_dir"

    for avi_file in "$input_dir"/*.avi; do
      [[ -e "$avi_file" ]] || continue

      local base_name="${avi_file:t:r}"
      local tmp_file="/tmp/${base_name}.avi"
      local output_file="$output_dir/${base_name}.mp4"

      echo "Converting: ($counter/$total_files) $avi_file → $output_file"

      v_fix_avi $avi_file $tmp_file
      read -r width height <<< $(v_info "$tmp_file" | python -c "import sys;w,h=sys.stdin.read().strip().rsplit(' ',1)[-1].split(',');print(f'{w} {h}')")
      # ffmpeg -i "$tmp_file" -c:v libx265 -preset veryslow -crf $quality -c:a copy "$output_file"
      video2x -i $tmp_file -o $output_file -w $width -h $height -p libplacebo --libplacebo-shader anime4k-v4.1-gan -c libx265 -e crf=$quality -e preset=slow -e tune=animation
      rm "$tmp_file"

      ((counter++))
    done

    echo "[+] Done"
  fi
}

function img2b64() {
  if [ -z "$1" ]; then
    echo "Usage: $0 <dir> [output]"
    return 0
  fi

  local dir="$1"
  if [[ ! -d "$dir" ]]; then
    echo "Error: invalid directory"
    return 1
  fi

  local output_file="${2:-output.b64.json}"

  local tmp_json=$(mktemp)
  echo "{" > "$tmp_json"

  local first=1

  setopt EXTENDED_GLOB

  # Pattern: "<digits><space><anything>.png"
  for file in $dir/*; do
    [[ -e "$file" ]] || continue

    local filename="${file##*/}"

    # Validate pattern: digits + space + name + .png
    if [[ ! "$filename" =~ ^([0-9]+)\ (.+)\.png$ ]]; then
      continue
    fi

    echo "Processing: $file"

    local avif_file="${file%.png}.avif"

    # PNG → AVIF
    avifenc "$file" --qalpha 50 -q 50 -y 420 "$avif_file" >/dev/null 2>&1

    # Base64 encode AVIF
    local DATA_URL="$(base64 -w 0 "$avif_file")"

    # JSON key: remove dir prefix, remove .png, strip digits + space
    local base="${file##*/}"     # file name only
    local key="${base%.png}"
    key="${key##[0-9]## }"

    # Add comma except for first entry
    if (( first )); then
      first=0
    else
      echo "," >> "$tmp_json"
    fi

    printf '  "%s": "%s"' \
      "$key" \
      "$DATA_URL" >> "$tmp_json"
  done

  echo "\n}" >> "$tmp_json"

  mv "$tmp_json" "$output_file"

  echo "[+] Done"
}

function _tmux-run-all-in-win() {
  local win="$1"; shift

  (( $# >= 2 )) || { print -u2 "error: need >= 2 commands"; return 2; }
  [[ -n ${TMUX-} ]] || { print -u2 "error: not in tmux"; return 2; }
  [[ -n "$win" ]] || { print -u2 "error: missing window id"; return 2; }

  # cleanup in the target window
  tmux-run-clean -t "$win"

  # pick left-most pane in target window
  local target
  target="$(
    tmux list-panes -t "$win" -F '#{pane_id} #{pane_left}' \
    | sort -nk2,2 | head -n1 | awk '{print $1}'
  )" || return 1

  local n=$#
  local -a cmds
  cmds=("$@")

  typeset -Ag SPLITS
  SPLITS[2]="50"
  SPLITS[3]="70,50"
  SPLITS[4]="75,65,50"
  SPLITS[5]="80,75,65,45"
  SPLITS[6]="85,80,75,65,45"
  SPLITS[7]="85,85,80,75,65,45"
  SPLITS[8]="88,86,85,80,75,70,50"
  SPLITS[9]="88,86,85,80,75,70,65,50"

  local spec="${SPLITS[$n]}"
  [[ -n "$spec" ]] || { print -u2 "error: no split spec for n=$n"; return 1; }

  local -a pcts panes
  pcts=("${(@s:,:)spec}")
  (( ${#pcts} == n-1 )) || { print -u2 "error: spec for n=$n must have $((n-1)) values"; return 1; }

  local run_id
  run_id="$(tmux display-message -p '#S')" || return 1

  panes=("$target")
  local last="$target" new i
  for i in {1..$((n-1))}; do
    new="$(tmux split-window -v -t "$last" -p "${pcts[$i]}" -P -F '#{pane_id}')" || return 1
    panes+=("$new")
    last="$new"
  done

  for pane in "${panes[@]}"; do
    tmux set-option -p -t "$pane" @run_all_managed 1
    tmux set-option -p -t "$pane" @run_all_id "$run_id"
  done

  for (( i=1; i<=${#cmds}; i++ )); do
    tmux send-keys -t "${panes[$i]}" -- "${cmds[$i]}" C-m
  done
}

function tmux-run-all() {
  (( $# >= 2 )) || { print -u2 "error: need >= 2 commands"; return 2; }
  [[ -n ${TMUX-} ]] || { print -u2 "error: not in tmux"; return 2; }

  local win
  win="$(tmux display-message -p '#{window_id}')" || return 1
  _tmux-run-all-in-win "$win" "$@"
}

function tmux-run-all-in() {
  (( $# >= 3 )) || { print -u2 "error: usage: tmux-run-all-in <window> <cmd1> <cmd2> ..."; return 2; }
  [[ -n ${TMUX-} ]] || { print -u2 "error: not in tmux"; return 2; }

  local win_target="$1"; shift
  local win
  # display-message returns exit 0 with empty output for a non-existent window,
  # so check the result explicitly rather than relying on its exit status.
  win="$(tmux display-message -p -t "$win_target" '#{window_id}' 2>/dev/null)"
  [[ -n "$win" ]] || { print -u2 "error: unknown window target: $win_target"; return 2; }

  _tmux-run-all-in-win "$win" "$@"
}

function _tmux-run-clean-in-win() {
  local win="$1"

  [[ -n $TMUX ]] || { print -u2 "not in tmux"; return 2 }
  [[ -n "$win" ]] || { print -u2 "error: missing window id"; return 2 }

  local run_id panes=() p left pid managed rid
  run_id="$(tmux display-message -p '#S')" || return 1

  # collect all managed panes for this run IN THIS WINDOW ONLY
  while IFS=' ' read -r p left pid managed rid; do
    [[ $managed == 1 && $rid == $run_id ]] || continue
    panes+=("$p")
  done < <(tmux list-panes -t "$win" -F '#{pane_id} #{pane_left} #{pane_pid} #{@run_all_managed} #{@run_all_id}')

  (( ${#panes[@]} )) || return 0

  # survivor = left-most pane (in this window)
  local survivor="${panes[1]}"
  local min_left=99999
  while IFS=' ' read -r p left; do
    # only consider panes that are in our managed list
    if [[ " ${panes[*]} " == *" $p "* ]]; then
      (( left < min_left )) && survivor="$p" min_left=$left
    fi
  done < <(tmux list-panes -t "$win" -F '#{pane_id} #{pane_left}')

  local shell_pid
  local -a child_pids

  # kill **all child processes of panes**, including survivor, but not the shell itself
  for p in "${panes[@]}"; do
    shell_pid="$(tmux display-message -p -t "$p" '#{pane_pid}' 2>/dev/null)" || continue
    child_pids=($(pgrep -P "$shell_pid"))
    [[ ${#child_pids[@]} -gt 0 ]] && kill -TERM "${child_pids[@]}" 2>/dev/null
  done

  sleep 0.2

  # ensure all children are dead
  for p in "${panes[@]}"; do
    shell_pid="$(tmux display-message -p -t "$p" '#{pane_pid}' 2>/dev/null)" || continue
    child_pids=($(pgrep -P "$shell_pid"))
    [[ ${#child_pids[@]} -gt 0 ]] && kill -KILL "${child_pids[@]}" 2>/dev/null
  done

  # kill panes (scoped to window; avoid touching other windows)
  for p in "${panes[@]}"; do
    [[ "$p" == "$survivor" ]] && continue
    tmux list-panes -t "$win" -F '#{pane_id}' 2>/dev/null | grep -qx "$p" \
      && tmux kill-pane -t "$p"
  done

  tmux send-keys -t "$survivor"  clear C-m
}

function tmux-run-clean() {
  [[ -n $TMUX ]] || { print -u2 "not in tmux"; return 2 }
  local win
  win="$(tmux display-message -p '#{window_id}')" || return 1
  _tmux-run-clean-in-win "$win"
}

function tmux-run-clean-in() {
  [[ -n $TMUX ]] || { print -u2 "not in tmux"; return 2 }
  (( $# == 1 )) || { print -u2 "error: usage: tmux-run-clean-in <window>"; return 2 }

  local win_target="$1"
  local win
  # display-message returns exit 0 with empty output for a non-existent window,
  # so check the result explicitly rather than relying on its exit status.
  win="$(tmux display-message -p -t "$win_target" '#{window_id}' 2>/dev/null)"
  [[ -n "$win" ]] || { print -u2 "error: unknown window target: $win_target"; return 2; }

  _tmux-run-clean-in-win "$win"
}

function tmux-mark-pane() {
  [[ -n "$TMUX" ]] || return 0
  local role="$1"
  [[ -n "$role" ]] || return 1

  local cur="${TMUX_PANE:-$(tmux display-message -p '#{pane_id}')}"

  tmux list-panes -a -F '#{pane_id}|#{pane_option:@pane_role}' \
    | awk -F'|' -v r="$role" '{
        gsub(/\r/,"",$2);
        gsub(/^[ \t]+|[ \t]+$/,"",$2);
        if ($2 == r) print $1
      }' \
    | while IFS= read -r pid; do
        [[ -n "$pid" ]] && tmux set-option -p -u -t "$pid" @pane_role
      done

  tmux set-option -p -t "$cur" @pane_role "$role"
}

function chat-here() { tmux-mark-pane "chat" }
function work-here() {
    tmux-mark-pane "work"
    unsetopt CORRECT
    unsetopt CORRECT_ALL
}

function gi() {
  curl https://www.gitignore.io/api/$@ ;
}

_gitignireio_get_command_list() {
  curl -s https://www.gitignore.io/api/list | tr "," "\n"
}

_gitignireio () {
  compset -P '*,'
  compadd -S '' `_gitignireio_get_command_list`
}

compdef _gitignireio gi
