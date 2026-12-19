#!/usr/bin/env bash
# aw 자체 검증
#
# 실제 홈이나 사용자의 워커 기록을 건드리지 않습니다.
# AW_HOME 을 임시 디렉터리로 잡고, 에이전트 없이 평범한 명령으로만 시험합니다.

set -u

SRC_DIR=$(cd -- "$(dirname -- "$0")/.." && pwd)
AW="$SRC_DIR/aw"
PASS=0
FAIL=0
SKIP=0

skip()  { SKIP=$((SKIP+$1)); printf '  건너뜀 %d개 (%s)\n' "$1" "$2"; }
ok()    { PASS=$((PASS+1)); printf '  \033[32mOK\033[0m   %s\n' "$1"; }
ng()    { FAIL=$((FAIL+1)); printf '  \033[31mFAIL\033[0m %s\n' "$1"; }
head_() { printf '\n\033[1m%s\033[0m\n' "$1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1 (기대: [$2] 실제: [$3])"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) ng "$1 (출력: $(printf '%s' "$2" | head -12 | tr '\n' '|'))" ;; esac; }
hasnt() { case "$2" in *"$3"*) ng "$1" ;; *) ok "$1" ;; esac; }
# 같은 출력에 조각이 모두 있는지 한 번에 봅니다. 앞에 ! 를 붙인 조각은 없어야 합니다. 틀리면 어긋난 조각만 알립니다.
has_all() { # <이름> <출력> <조각...>
  ha_n=$1; ha_o=$2; shift 2; ha_bad=''
  for ha_s in "$@"; do
    case "$ha_s" in
      '!'*) case "$ha_o" in *"${ha_s#!}"*) ha_bad="$ha_bad [있으면 안 됨: ${ha_s#!}]" ;; esac ;;
      *) case "$ha_o" in *"$ha_s"*) ;; *) ha_bad="$ha_bad [$ha_s]" ;; esac ;;
    esac
  done
  if [ -z "$ha_bad" ]; then ok "$ha_n"; else ng "$ha_n (어긋남:$ha_bad 출력: $(printf '%s' "$ha_o" | head -12 | tr '\n' '|'))"; fi
}
# 조건이 맞을 때까지 0.2초마다 다시 봅니다 (최대 <횟수>번). 고정된 sleep 대신 씁니다.
waitfor() { # <횟수> <명령...>
  wf_n=$1; shift
  while [ "$wf_n" -gt 0 ]; do "$@" && return 0; wf_n=$((wf_n - 1)); sleep 0.2; done
  return 1
}
# 워커가 끝날 때까지(exit 파일) 0.1초마다 봅니다. aw wait 은 1초마다 봐서, 결과만 기다릴 때는 이것을 씁니다.
fin_in() { # <AW_HOME> <워커...>
  fi_h=$1; shift
  for fi_w in "$@"; do
    [ -d "$fi_h/workers/$fi_w" ] || continue   # 없는 워커는 기다리지 않음 (aw wait 이 코드 4 로 알림)
    fi_i=0; while [ ! -f "$fi_h/workers/$fi_w/exit" ] && [ "$fi_i" -lt 300 ]; do fi_i=$((fi_i + 1)); sleep 0.1; done
  done
}
fin() { fin_in "$AW_HOME" "$@"; }
# 여러 워커를 나란히 멈춥니다 (aw stop 은 워커마다 0.3초쯤 기다려서, 하나씩 하면 오래 걸림)
stop_all() { sa_p=''; for sa_w in "$@"; do "$AW" stop "$sa_w" >/dev/null 2>&1 & sa_p="$sa_p $!"; done; wait $sa_p; }
# 출력마다 따로 봅니다 (여러 명령의 출력을 한 검사로 묶을 때, 조각이 엉뚱한 출력에서 맞지 않게).
# 쌍마다 출력에 조각이 있는지, 앞에 ! 를 붙이면 없는지. 틀린 쌍만 그 출력과 함께 알립니다.
has_each() { # <이름> <출력1> <조각1> [<출력2> <조각2> ...]
  he_n=$1; shift; he_bad=''
  while [ $# -ge 2 ]; do
    case "$2" in
      '!'*) case "$1" in *"${2#!}"*) he_bad="$he_bad [있으면 안 됨: ${2#!} / 출력: $(printf '%s' "$1" | head -8 | tr '\n' '|')]" ;; esac ;;
      *) case "$1" in *"$2"*) ;; *) he_bad="$he_bad [$2 / 출력: $(printf '%s' "$1" | head -8 | tr '\n' '|')]" ;; esac ;;
    esac
    shift 2
  done
  if [ -z "$he_bad" ]; then ok "$he_n"; else ng "$he_n (어긋남:$he_bad)"; fi
}
# 명령의 출력(오류 출력 포함)에 조각이 나올 때까지 0.2초마다 다시 돌립니다 (최대 <횟수>번). 마지막 출력은 $uh 에.
until_has() { # <횟수> <조각> <명령...>
  uh_n=$1; uh_s=$2; shift 2
  while :; do
    uh=$("$@" 2>&1)
    case "$uh" in *"$uh_s"*) return 0 ;; esac
    uh_n=$((uh_n - 1)); [ "$uh_n" -gt 0 ] || return 1
    sleep 0.2
  done
}
state_in() { # <AW_HOME> <워커>  list --json 의 상태
  env AW_HOME="$1" "$AW" list --json | sed -n 's/.*"name":"'"$2"'","state":"\([a-z]*\)".*/\1/p'
}

TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/aw-test.XXXXXX") || exit 1
trap 'rm -rf "$TMPROOT"' EXIT
# macOS 의 TMPDIR 끝 빗금과 /tmp, /var 링크를 풀어 실제 경로로 비교합니다.
tmp_real=$(CDPATH= cd -- "$TMPROOT" && pwd -P) || exit 1
TMPROOT=$tmp_real
export AW_HOME="$TMPROOT/awhome"
# 이 컴퓨터에 켜 둔 지시문과 기본 옵션이 시험용 명령에 붙지 않게 합니다 (그 시험은 따로 켬).
export AW_BRIEF="$TMPROOT/brief"
NO_DEFAULTS="$TMPROOT/no-defaults"   # 만들지 않는 파일: 기본 옵션이 꺼진 상태
export AW_DEFAULTS="$NO_DEFAULTS"
# aw pick 도 이 컴퓨터의 설정·키를 읽지 않게 합니다. 네트워크에는 나가지 않습니다 (curl 을 가짜로 바꿈).
export AW_PICK="$TMPROOT/pick" AW_PICK_KEYFILE="$TMPROOT/typesafe-key"
unset TYPESAFE_API_KEY TYPESAFE_BASE_URL TYPESAFE_DEFAULT_MODEL AW_PICK_MIN_CONFIDENCE AW_PICK_FALLBACK
# claude 프로필도 이 컴퓨터의 셸 설정(claude-use, AW_CLAUDE_PROFILE)을 따르지 않게 합니다.
unset AW_CLAUDE_PROFILE CLAUDE_CONFIG_DIR AW_CODEX_PROFILE AW_AGY_PROFILE AW_AGY_USAGE_TTL
# agy 계정 폴더도 이 컴퓨터의 ~/.gemini-profiles 를 건드리지 않게 합니다 (HOME 을 바꾸지 않는 시험이 있음).
export AGY_PROFILE_ROOT="$TMPROOT/gemini-profiles"
# claude 의 긴 토큰도 이 컴퓨터의 것(셸 변수, ~/.config/agent-worker/tokens)을 쓰지 않게 합니다.
unset CLAUDE_CODE_OAUTH_TOKEN AW_NO_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_API_KEY
export AW_TOKENS="$TMPROOT/tokens"
# agy 는 기본이 ACP 지만, 대부분의 시험은 -p 만 아는 가짜 agy 를 씁니다. ACP 시험(30)은 따로 켭니다.
export AW_ACP=0
export AW_APP_SERVER=0
# 새 버전 확인은 GitHub 에 묻습니다. 시험은 끄고, 그 시험(36)만 로컬 파일로 켭니다.
export AW_UPDATE_CHECK=0
# 모델 목록도 이 컴퓨터의 codex 설정(~/.codex)을 읽지 않게 합니다 (그 시험은 따로 가짜를 둠).
export CODEX_HOME="$TMPROOT/no-codex-home"
# claude 프로필(aw run --profile, aw gateway)도 이 컴퓨터의 ~/.claude-profiles 를 건드리지 않게 합니다.
export CLAUDE_PROFILE_ROOT="$TMPROOT/claude-profiles"
export AW_GATEWAY_KEYS="$TMPROOT/gateway-keys"
# 계정 설정(aw profile pool·use)도 이 컴퓨터의 것을 읽지 않게 합니다.
export AW_PROFILES="$TMPROOT/profiles-conf"

head_ "1. 문법 검사"
for s in sh bash zsh; do
  command -v "$s" >/dev/null 2>&1 || { skip 2 "$s 없음"; continue; }
  if "$s" -n "$AW" 2>/dev/null; then ok "$s -n aw"; else ng "$s -n aw"; fi
  if "$s" -n "$0"; then ok "$s -n $0"; else ng "$s -n $0"; fi
done
# bash 3.2 는 명령 치환 안에서 패턴 앞에 괄호가 없으면 패턴 끝을 명령 치환 끝으로 읽습니다.
# 새 bash 에서도 한 줄로 쓴 case 의 첫 패턴을 검사합니다.
if LC_ALL=C grep -nE '\$\([[:blank:]]*case[[:blank:]]+.*[[:blank:]]in[[:blank:]]+[^([:blank:]]' "$AW" "$0"; then
  ng 'bash 3.2 명령 치환 안의 case 패턴에 여는 괄호가 없음'
elif [ "$?" -eq 1 ]; then
  ok 'bash 3.2 명령 치환 안의 case 패턴'
else
  ng 'bash 3.2 명령 치환 검사 실패'
fi
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S error "$AW" >/dev/null 2>&1 && ok "shellcheck (error 수준)" || ng "shellcheck 오류"
else
  skip 1 "shellcheck 없음"
fi

# GNU 와 BSD script 는 명령을 받는 방법이 다릅니다.
tty_kind=''
if command -v script >/dev/null 2>&1; then
  if script -qec true /dev/null </dev/null >/dev/null 2>&1; then tty_kind=gnu
  elif script -q /dev/null true </dev/null >/dev/null 2>&1; then tty_kind=bsd
  fi
fi
in_tty() {
  case "$tty_kind" in
    gnu) script -qec "$1" /dev/null ;;
    # BSD script 는 파이프가 바로 닫히면 첫 답보다 먼저 EOF 를 보낼 수 있습니다.
    bsd) { cat; sleep 1; } | script -q /dev/null sh -c "$1" ;;
  esac
}

head_ "2. 기본 수명 주기"
"$AW" run -n basic -- sh -c 'echo 한줄; sleep 1; echo 두줄' >/dev/null 2>&1
state=$("$AW" list --json | sed -n 's/.*"name":"basic","state":"\([a-z]*\)".*/\1/p')
check "띄운 직후 running" running "$state"
"$AW" wait basic >/dev/null 2>&1; rc=$?
state=$("$AW" list --json | sed -n 's/.*"name":"basic","state":"\([a-z]*\)".*/\1/p')
check "wait 은 코드 0, 결과 내용 그대로, 끝난 뒤 done" "$(printf '0|한줄\n두줄|done')" "$rc|$("$AW" result basic)|$state"

head_ "3. 실패와 중단"
"$AW" run -n failing -- sh -c 'echo 나쁨 >&2; exit 7' >/dev/null 2>&1
fin failing; "$AW" wait failing >/dev/null 2>&1; rc=$?
state=$("$AW" list --json | sed -n 's/.*"name":"failing","state":"\([a-z]*\)".*/\1/p')
check "실패 워커: wait 은 1, 종료 코드 7 기록, 표준 오류 보존, 상태 failed" "1 7 나쁨 failed" \
  "$rc $(cat "$AW_HOME/workers/failing/exit") $("$AW" errs failing) $state"

# 프로세스가 사라졌는지 (stop 뒤에 0.2초마다, 최대 3초)
gone() { for g_p in "$@"; do kill -0 "$g_p" 2>/dev/null && return 1; done; return 0; }
kids_of() { ps -eo pid=,ppid= | awk -v p="$1" '$2==p {print $1}'; }
# macOS 에서는 aw 와 마찬가지로 perl 로 새 세션을 만듭니다.
setsid_cmd=$(command -v setsid || :)
if [ -z "$setsid_cmd" ] && command -v perl >/dev/null 2>&1; then
  setsid_cmd="$TMPROOT/setsid"
  printf '%s\n' '#!/usr/bin/env perl' 'use POSIX ();' 'defined POSIX::setsid() or die; exec @ARGV;' > "$setsid_cmd"
  chmod +x "$setsid_cmd"
fi
if [ -n "$setsid_cmd" ]; then
  # 명령이 스스로 새 그룹으로 빠져나가면 워커 그룹은 비어 버립니다.
  # 그룹만 보고 "끝났다" 판정하면 명령이 살아남은 채 stopped 로 기록됩니다.
  # 이때 stop 은 몇 초 기다리므로 먼저 띄워 뒤에서 멈추고, 이 절 끝에 봅니다.
  "$AW" run -n breakout -- "$setsid_cmd" sleep 300 >/dev/null 2>&1
  bpid=$(cat "$AW_HOME/workers/breakout/pid" 2>/dev/null || printf '')
  # macOS ps 에는 sid 가 없어 새 그룹의 리더가 됐는지 확인합니다.
  sid_field=sid
  ps -o sid= -p $$ >/dev/null 2>&1 || sid_field=pgid
  escaped() { [ -n "$bpid" ] && [ "$(ps -o "$sid_field=" -p "$bpid" 2>/dev/null | tr -d ' ')" = "$bpid" ]; }
  waitfor 10 escaped || ng "breakout 이 새 그룹으로 빠져나가지 못함"
  "$AW" stop breakout >/dev/null 2>&1 &
  bstop=$!
fi
"$AW" run -n longjob --tag 꼬리 -- sleep 300 >/dev/null 2>&1
# 도는 워커의 aw status: 0.25.0~0.27.0 에서는 exit 파일이 없어 한도 확인(limit_hit)의 cat 이 실패했고, set -e 로
# 꼬리표 줄까지만 찍고 코드 1 로 끝났습니다 (다른 세션의 제보).
out=$("$AW" status longjob 2>&1); rc=$?
has_all "도는 워커의 aw status 가 끝까지 (경과 줄, 꼬리표 줄, 코드 0)" "$out
rc=$rc" "경과" "꼬리표   : 꼬리" "rc=0"
pid=$(cat "$AW_HOME/workers/longjob/pid" 2>/dev/null)
"$AW" stop longjob >/dev/null 2>&1
waitfor 15 gone "$pid"
state=$("$AW" list --json | sed -n 's/.*"name":"longjob","state":"\([a-z]*\)".*/\1/p')
check "stop 후 상태 stopped, 프로세스도 실제로 죽음" "stopped 죽음" "$state $(gone "$pid" && echo 죽음 || echo 살아있음)"

# stop 은 프로세스 그룹째 끊어야 합니다. 에이전트가 띄운 하위 프로세스(테스트
# 러너 등)가 고아로 남으면 워커는 사라졌는데 일은 계속 도는 상태가 됩니다.
# pgid 에 기대지 않고, 실제로 띄운 자식 pid 가 죽었는지로 확인합니다.
"$AW" run -n withkids -- sh -c 'sleep 313 & sleep 313 & wait' >/dev/null 2>&1
wpid=$(cat "$AW_HOME/workers/withkids/pid" 2>/dev/null || printf '')
two_kids() { [ "$(kids_of "$wpid" | grep -c '[0-9]')" -ge 2 ]; }
waitfor 25 two_kids
kids=$(kids_of "$wpid")
nkids=$(printf '%s\n' "$kids" | grep -c '[0-9]')
"$AW" stop withkids >/dev/null 2>&1
waitfor 15 gone $kids
alive=0
for k in $kids; do kill -0 "$k" 2>/dev/null && alive=$((alive+1)); done
state=$("$AW" list --json | sed -n 's/.*"name":"withkids","state":"\([a-z]*\)".*/\1/p')
check "하위 프로세스(2개 이상)까지 stop 이 정리하고 (고아 없음) 상태는 stopped" "2개이상 0 stopped" \
  "$([ "$nkids" -ge 2 ] && echo 2개이상 || echo "$nkids") $alive $state"
# 에이전트는 도구 명령을 새 세션으로 떼어 띄웁니다 (실측: claude, codex). 그룹째 끊어도
# 남으므로, 부모-자식으로 찾은 하위 프로세스도 끊어야 합니다.
if [ -n "$setsid_cmd" ]; then
  "$AW" run -n newsess -- sh -c '"$@" & wait' sh "$setsid_cmd" sh -c 'echo $$ > "$AW_HOME/new.pid"; exec sleep 317' >/dev/null 2>&1
  sp_of() { sp=$(cat "$AW_HOME/new.pid" 2>/dev/null); [ -n "$sp" ]; }
  waitfor 25 sp_of
  "$AW" stop newsess >/dev/null 2>&1
  waitfor 15 gone $sp
  alive=0; for k in $sp; do kill -0 "$k" 2>/dev/null && alive=1; done
  check "stop 이 새 세션으로 빠져나간 하위 프로세스도 끊음" "있었음 0" "$([ -n "$sp" ] && echo 있었음 || echo 안떴음) $alive"
  if [ "$alive" = 1 ]; then kill -KILL "$sp" 2>/dev/null; fi

  # 새 세션은 터미널에서도 떨어져야 멀티플렉서가 워커를 pane 과 잇지 못합니다.
  gpid=$(cat "$AW_HOME/workers/withkids/pgid" 2>/dev/null || printf '')
  if [ -n "$tty_kind" ]; then
    in_tty "'$AW' run -n sess -- sh -c 'ps -o pgid= -p \$\$; ps -o tty= -p \$\$'" </dev/null >/dev/null 2>&1
  else
    "$AW" run -n sess -- sh -c 'ps -o pgid= -p $$; ps -o tty= -p $$' >/dev/null 2>&1
  fi
  fin sess
  sg=$(tr -d ' ' < "$AW_HOME/workers/sess/pgid" 2>/dev/null)
  check "새 세션으로 띄우면 pgid 를 남기고, 워커 명령은 run.sh 가 이끄는 그 새 그룹 안" "pgid있음 $sg" \
    "$([ -n "$gpid" ] && echo pgid있음 || echo pgid없음) $("$AW" result sess | sed -n 1p | tr -d ' ')"
  if [ -n "$tty_kind" ] || tty -s 2>/dev/null; then
    case "$("$AW" result sess | sed -n 2p | tr -d ' ')" in
      '?' | '??' | '') ok "터미널에서 돌려도 워커는 터미널에서 떨어져 뜸" ;;
      *) ng "워커가 터미널을 물려받음: $("$AW" result sess | sed -n 2p)" ;;
    esac
  else skip 1 "터미널과 가상 터미널 없음"
  fi

  wait "$bstop"
  waitfor 15 gone "$bpid"
  if [ -n "$bpid" ] && kill -0 "$bpid" 2>/dev/null; then
    ng "명령이 제 그룹으로 빠져나가면 stop 이 놓침"
    kill -KILL "$bpid" 2>/dev/null || true
  else
    ok "제 그룹으로 빠져나간 명령도 stop 이 정리"
  fi
else skip 4 "새 세션을 만들 setsid 와 perl 없음"
fi

head_ "4. 표준 입력"
"$AW" run -n stdin-default -- cat >/dev/null 2>&1
printf '첫 줄\n둘째 줄\n' > "$TMPROOT/prompt.txt"
"$AW" run -n stdin-file -f "$TMPROOT/prompt.txt" -- cat >/dev/null 2>&1
fin stdin-default stdin-file; "$AW" wait stdin-default stdin-file --timeout 15 >/dev/null 2>&1
check "기본 표준 입력은 /dev/null (멈추지 않음), --stdin-file 은 표준 입력으로" "$(printf '|첫 줄\n둘째 줄')" \
  "$("$AW" result stdin-default)|$("$AW" result stdin-file)"

head_ "5. 인자와 환경변수 보존"
"$AW" run -n quoting -- sh -c 'printf "%s\n" "따옴표 '"'"' 큰 \" 달러 \$HOME 역슬래시 \\"' >/dev/null 2>&1
"$AW" run -n envtest -e AW_TEST_VAR=값 -- sh -c 'echo "$AW_TEST_VAR"' >/dev/null 2>&1
# 값에 공백이 있으면 예전엔 export 줄이 쪼개져 조용히 깨졌습니다.
"$AW" run -n env-space -e 'AW_TEST_VAR=여러 낱말 값' -- sh -c 'echo "$AW_TEST_VAR"' >/dev/null 2>&1
"$AW" run -n env-quote -e "AW_TEST_VAR=작은'따옴표 \"큰\" \$HOME" -- sh -c 'echo "$AW_TEST_VAR"' >/dev/null 2>&1
"$AW" run -n env-many -e 'A=첫 값' -e 'B=둘째 값' -- sh -c 'echo "[$A][$B]"' >/dev/null 2>&1
# 워커 안의 에이전트가 자기가 워커인지 알 수 있어야 스킬이 중첩을 막을 수 있습니다.
AW_WORKER='' "$AW" run -n env-worker -- sh -c 'echo "$AW_WORKER"' >/dev/null 2>&1
# 터미널 멀티플렉서(tuios, herdr)가 pane 의 셸에 붙이는 이름표는 워커에 넘기지 않습니다. 물려받으면 워커 안
# claude 의 훅이 워커 대화를 그 pane 의 대화로 보고해, 재부팅 뒤 pane 이 워커 대화로 되살아났습니다 (실측).
TUIOS_PANE_ID=p1 TUIOS_SESSION=s1 TUIOS_PANE_TOKEN=t1 HERDR_ENV=1 HERDR_PANE_ID=h1 TUIOSX=keep AW_TEST_VAR=keep \
  "$AW" run -n env-pane -- sh -c 'env | grep -E "^(TUIOS|HERDR)_" | sort; echo "[$AW_WORKER][$TUIOSX][$AW_TEST_VAR]"' >/dev/null 2>&1
TUIOS_PANE_ID=p1 "$AW" run -n env-pane-e -e TUIOS_PANE_ID=mine -- sh -c 'echo "$TUIOS_PANE_ID"' >/dev/null 2>&1
# --profile 도 같은 자리에 쌓이므로 경로에 공백이 있으면 함께 깨졌습니다.
mkdir -p "$TMPROOT/공백 있는 경로/work" "$TMPROOT/spbin"
printf '#!/bin/sh\necho "$CLAUDE_CONFIG_DIR"\n' > "$TMPROOT/spbin/claude"; chmod +x "$TMPROOT/spbin/claude"
PATH="$TMPROOT/spbin:$PATH" CLAUDE_PROFILE_ROOT="$TMPROOT/공백 있는 경로" "$AW" run -n prof-space2 --profile work -- claude -p x >/dev/null 2>&1
fin quoting envtest env-space env-quote env-many env-worker env-pane env-pane-e prof-space2
check "특수문자가 그대로 전달됨" '따옴표 '"'"' 큰 " 달러 $HOME 역슬래시 \' "$("$AW" result quoting)"
check "--env 전달: 값에 공백, 따옴표와 \$, 여러 번 줘도 각각 온전함" "값|여러 낱말 값|작은'따옴표 \"큰\" \$HOME|[첫 값][둘째 값]" \
  "$("$AW" result envtest)|$("$AW" result env-space)|$("$AW" result env-quote)|$("$AW" result env-many)"
check "워커 안에서 AW_WORKER 가 워커 이름" env-worker "$("$AW" result env-worker)"
check "pane 이름표(TUIOS_*, HERDR_*)는 워커에 안 넘기고 나머지는 그대로, -e 로 직접 준 이름표는 넘김" "[env-pane][keep][keep]|mine" \
  "$("$AW" result env-pane)|$("$AW" result env-pane-e)"
check "--profile 경로에 공백이 있어도 온전함" "$TMPROOT/공백 있는 경로/work" "$("$AW" result prof-space2)"

head_ "6. JSON 출력과 필드 추출"
json='{"is_error":false,"result":"여러 줄\n\"인용\" 포함","session_id":"abc-123"}'
"$AW" run -n jsonout -- printf '%s' "$json" >/dev/null 2>&1
"$AW" run -n jsonnum -- printf '%s' '{"num_turns":3,"cost":0.25,"x":null}' >/dev/null 2>&1
fin jsonout jsonnum
check "--field: 문자열(줄바꿈·인용), session_id, 따옴표 없는 값(false), 숫자, 소수" \
  "$(printf '여러 줄\n"인용" 포함|abc-123|false|3|0.25')" \
  "$("$AW" result jsonout --field result)|$("$AW" result jsonout --field session_id)|$("$AW" result jsonout --field is_error)|$("$AW" result jsonnum --field num_turns)|$("$AW" result jsonnum --field cost)"
if "$AW" list --json | tail -1 | grep -q '^\]$'; then ok "list --json 이 올바르게 닫힘"; else ng "list --json 형식 오류"; fi

head_ "7. 이름 검증"
took=''
for bad in "../evil" "a b" ".hidden" ""; do "$AW" run -n "$bad" -- true >/dev/null 2>&1 && took="$took [$bad]"; done
[ -d "$AW_HOME/workers/../evil" ] && took="$took (경로 탈출로 디렉터리가 생김)"
check "잘못된 이름(../evil, 공백, 점으로 시작, 빈 것)은 거부, 경로 탈출 없음" "" "$took"
if "$AW" run -n basic -- true >/dev/null 2>&1; then ng "이름 중복을 허용함"; else ok "이름 중복 거부"; fi

head_ "8. 셸에서 떼어내기"
sh -c "AW_HOME='$AW_HOME' '$AW' run -n detached -- sh -c 'sleep 1; echo 살아남음'" >/dev/null 2>&1
fin detached; "$AW" wait detached --timeout 30 >/dev/null 2>&1
check "부모 셸이 끝나도 워커가 완주" 살아남음 "$("$AW" result detached)"

head_ "9. git worktree 격리"
REPO="$TMPROOT/repo"
mkdir -p "$REPO"
(cd "$REPO" && git init -q && git -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init)
"$AW" run -n wt -d "$REPO" -w feat/aw-test -- sh -c 'git branch --show-current' >/dev/null 2>&1
fin wt
check "worktree 디렉터리를 만들고 그 안에서 새 브랜치로 실행됨" "feat/aw-test 있음" \
  "$("$AW" result wt) $([ -d "$REPO/.aw-worktrees/wt" ] && echo 있음 || echo 없음)"
"$AW" rm wt >/dev/null 2>&1
if [ -d "$REPO/.aw-worktrees/wt" ]; then ng "rm 후에도 worktree 가 남음"; else ok "rm 이 worktree 까지 정리"; fi
if "$AW" run -n notgit -d "$TMPROOT" -w some/branch -- true >/dev/null 2>&1; then
  ng "git 저장소가 아닌데 worktree 를 만듦"
else
  ok "git 저장소가 아니면 worktree 거부"
fi

head_ "10. 정리"
"$AW" run -n tokeep -- sleep 60 >/dev/null 2>&1
"$AW" clean >/dev/null 2>&1
"$AW" rm tokeep >/dev/null 2>&1; rc=$?
check "clean 은 실행 중 워커를 남기고 끝난 워커를 지움, 실행 중 워커는 rm 거부" "남김 지움 거부" \
  "$([ -d "$AW_HOME/workers/tokeep" ] && echo 남김 || echo 지움) $([ -d "$AW_HOME/workers/basic" ] && echo 남김 || echo 지움) $([ "$rc" -ne 0 ] && echo 거부 || echo 지움)"
"$AW" clean --all >/dev/null 2>&1
if [ -d "$AW_HOME/workers/tokeep" ]; then ng "clean --all 이 안 지움"; else ok "clean --all 이 실행 중 워커까지 정리"; fi

# prune: 프로세스가 사라진 워커(lost)만 지움. 그룹에 남은 것이 있거나 worktree 에 변경이 있으면 남김
set_boot() { # <워커> <부팅 ID>  재부팅 전에 띄운 것처럼 meta 의 부팅 ID 를 바꿈
  sb_m="$AW_HOME/workers/$1/meta"
  { grep -v '^boot=' "$sb_m"; printf 'boot=%s\n' "$2"; } > "$sb_m.tmp" && mv "$sb_m.tmp" "$sb_m"
}
"$AW" run -n pr-done -- true >/dev/null 2>&1
fin pr-done
if [ -r /proc/sys/kernel/random/boot_id ]; then
  check "meta 에 부팅 ID 를 적음" "$(cat /proc/sys/kernel/random/boot_id)" "$(sed -n 's/^boot=//p' "$AW_HOME/workers/pr-done/meta")"
elif boot=$(sysctl -n kern.bootsessionuuid 2>/dev/null) && [ -n "$boot" ]; then
  check "meta 에 부팅 ID 를 적음" "$boot" "$(sed -n 's/^boot=//p' "$AW_HOME/workers/pr-done/meta")"
else skip 1 "부팅 ID 를 조회할 수 없음"
fi
check "lost 가 없으면 그렇게 알림" "프로세스가 사라진 워커가 없습니다." "$("$AW" prune 2>&1)"

# 재부팅 전에 띄운 워커: pid 가 살아 있어도(이제 남의 프로세스일 수 있음) lost
"$AW" run -n pr-boot -- sleep 30 >/dev/null 2>&1
pb_pid=$(cat "$AW_HOME/workers/pr-boot/pid"); pb_g=$(cat "$AW_HOME/workers/pr-boot/pgid" 2>/dev/null)
set_boot pr-boot not-this-boot
has_each "재부팅 전에 띄운 워커는 lost, stop 은 신호를 보내지 않음" "$("$AW" status pr-boot)" "상태     : lost" \
  "$("$AW" stop pr-boot 2>&1)" "재부팅 전에 띄운 워커라"
t0=$(date +%s); "$AW" wait pr-boot --timeout 20 >/dev/null 2>&1; rc=$?
check "그 pid 의 프로세스는 건드리지 않고, wait 은 기다리지 않고 바로 1" "살아있음 1 바로" \
  "$(kill -0 "$pb_pid" 2>/dev/null && echo 살아있음 || echo 끊김) $rc $([ $(( $(date +%s) - t0 )) -lt 5 ] && echo 바로 || echo 기다림)"
has_all "prune 이 재부팅 전 워커를 지움" "$("$AW" prune 2>&1)
dir=$([ -d "$AW_HOME/workers/pr-boot" ] && echo 남음 || echo 지워짐)" "지움: pr-boot (재부팅 전에 띄움" "dir=지워짐"
if [ -n "$pb_g" ]; then kill -9 "-$pb_g" 2>/dev/null; else kill -9 "$pb_pid" 2>/dev/null; fi

# 막 띄우는 중(pid 가 아직 없음)일 수 있으면 1분은 남김
mkdir -p "$AW_HOME/workers/pr-young"; printf 'name=pr-young\n' > "$AW_HOME/workers/pr-young/meta"
"$AW" prune >/dev/null 2>&1
young=$([ -d "$AW_HOME/workers/pr-young" ] && echo 남김 || echo 지움)
touch -t 202001010000 "$AW_HOME/workers/pr-young"
"$AW" prune >/dev/null 2>&1
check "pid 가 없는 워커: 갓 만든 것은 남기고 오래된 것은 지움" "남김 지움" "$young $([ -d "$AW_HOME/workers/pr-young" ] && echo 남김 || echo 지움)"

if [ -n "$setsid_cmd" ]; then
  # 그룹째 죽어 종료 코드를 남기지 못한 워커
  "$AW" run -n pr-lost -- sleep 30 >/dev/null 2>&1
  pl_pid=$(cat "$AW_HOME/workers/pr-lost/pid")
  kill -9 "-$(cat "$AW_HOME/workers/pr-lost/pgid")" 2>/dev/null; waitfor 15 gone "$pl_pid"
  has_all "그룹째 죽은 워커는 lost, prune --dry-run 은 지울 것을 보여 주기만 함" "$("$AW" status pr-lost)
$("$AW" prune --dry-run 2>&1)
dir=$([ -d "$AW_HOME/workers/pr-lost" ] && echo 남음 || echo 지워짐)" "상태     : lost" "지울 것: pr-lost (프로세스가 사라짐" "dir=남음"
  "$AW" prune >/dev/null 2>&1
  check "prune 이 lost 워커는 지우고 끝난 워커(done)는 남김" "지워짐 남음" \
    "$([ -d "$AW_HOME/workers/pr-lost" ] && echo 남음 || echo 지워짐) $([ -d "$AW_HOME/workers/pr-done" ] && echo 남음 || echo 지워짐)"

  # 명령은 죽었지만 그룹에 하위 프로세스가 남음 (에이전트가 띄운 서버 같은 것)
  "$AW" run -n pr-kids -- sh -c 'sleep 30 & sleep 30' >/dev/null 2>&1
  pk_pid=$(cat "$AW_HOME/workers/pr-kids/pid"); pk_lead=$(cat "$AW_HOME/workers/pr-kids/pgid")
  has_kid() { [ -n "$(kids_of "$pk_pid")" ]; }
  waitfor 25 has_kid
  kill -9 "$pk_lead" "$pk_pid" 2>/dev/null; waitfor 15 gone "$pk_lead" "$pk_pid"
  has_all "그룹에 살아 있는 것이 있으면 기록을 남기고 알림" "$("$AW" prune 2>&1)
dir=$([ -d "$AW_HOME/workers/pr-kids" ] && echo 남음 || echo 지워짐)" "남김: pr-kids" "dir=남음"
  "$AW" stop pr-kids >/dev/null 2>&1
  if kill -0 "-$pk_lead" 2>/dev/null; then ng "stop 뒤에도 그룹이 남음"; else ok "남은 그룹은 aw stop 으로 끊김"; fi
  "$AW" rm pr-kids >/dev/null 2>&1

  # worktree 에 커밋하지 않은 변경이 있으면 남김
  "$AW" run -n pr-wt -d "$REPO" -w feat/pr -- sh -c 'printf x > new.txt; sleep 30' >/dev/null 2>&1
  pw_pid=$(cat "$AW_HOME/workers/pr-wt/pid")
  waitfor 25 test -f "$REPO/.aw-worktrees/pr-wt/new.txt"
  kill -9 "-$(cat "$AW_HOME/workers/pr-wt/pgid")" 2>/dev/null; waitfor 15 gone "$pw_pid"
  has_all "worktree 에 변경이 있으면 알리고 그 worktree 는 그대로 남김" "$("$AW" prune 2>&1)
file=$([ -f "$REPO/.aw-worktrees/pr-wt/new.txt" ] && echo 남음 || echo 지워짐)" "커밋하지 않은 변경이 있습니다" "file=남음"
  "$AW" rm pr-wt >/dev/null 2>&1
else skip 5 "새 세션을 만들 setsid 와 perl 없음"
fi
"$AW" clean >/dev/null 2>&1

head_ "11. 컨텍스트 한도 경고"
# 실제 에이전트 없이 같은 이름의 가짜 명령으로 시험합니다.
STUB="$TMPROOT/stub"
mkdir -p "$STUB"
for n in devin claude; do printf '#!/bin/sh\nexit 0\n' > "$STUB/$n"; chmod +x "$STUB/$n"; done
PATH="$STUB:$PATH"; export PATH

# 한글 1.5MB ≈ 74만 토큰 (devin 한도 262K 초과)
yes '가나다라마바사아자차카타파하 한국어 예시 문장입니다' | head -n 20000 > "$TMPROOT/big-ko.txt"
# 영어 224KB ≈ 5.6만 토큰 (한도 안쪽)
yes 'this is an english sample sentence for token estimation' | head -n 4000 > "$TMPROOT/small-en.txt"

out=$("$AW" run -n ctx-big -f "$TMPROOT/big-ko.txt" -- devin -p 2>&1)
est=$(sed -n 's/^input_tokens_est=//p' "$AW_HOME/workers/ctx-big/meta")
has_all "한도를 넘으면 경고하고 추정 토큰 수를 meta 에 기록 ($est)" "$out
est=$([ "${est:-0}" -gt 262000 ] && echo 넘음 || echo "$est")" "컨텍스트 한도" "est=넘음"

# 한도 안쪽, 에이전트별 한도(claude 는 1M), --max-input-tokens 0 이면 조용함
quiet=''
out=$("$AW" run -n ctx-small -f "$TMPROOT/small-en.txt" -- devin -p 2>&1); case "$out" in *"컨텍스트 한도"*) quiet="$quiet [한도 안쪽]" ;; esac
out=$("$AW" run -n ctx-claude -f "$TMPROOT/big-ko.txt" -- claude -p 2>&1); case "$out" in *"컨텍스트 한도"*) quiet="$quiet [claude 1M]" ;; esac
out=$("$AW" run -n ctx-off -f "$TMPROOT/big-ko.txt" --max-input-tokens 0 -- devin -p 2>&1); case "$out" in *"컨텍스트 한도"*) quiet="$quiet [--max-input-tokens 0]" ;; esac
check "한도 안쪽, 에이전트별 한도(claude 1M), --max-input-tokens 0 이면 경고하지 않음 (경고한 것)" "" "$quiet"

AW_CONFIG="$TMPROOT/contexts"; export AW_CONFIG
printf 'claude 100\n' > "$AW_CONFIG"
out=$("$AW" run -n ctx-override -f "$TMPROOT/small-en.txt" -- claude -p 2>&1)
case "$out" in *"한도 100"*) ok "사용자 설정이 기본값을 덮어씀" ;; *) ng "설정 파일이 반영되지 않음" ;; esac
unset AW_CONFIG
case "$("$AW" contexts)" in *devin*262000*) ok "aw contexts 가 표를 보여줌" ;; *) ng "aw contexts 출력 이상" ;; esac
"$AW" clean --all >/dev/null 2>&1

head_ "12. 에이전트별 기본 옵션 (옵트인)"
DSTUB="$TMPROOT/dstub"
mkdir -p "$DSTUB"
for n in agy claude devin kiro-cli myagent; do printf '#!/bin/sh\nprintf "%%s\\n" "$@"\n' > "$DSTUB/$n"; chmod +x "$DSTUB/$n"; done
PATH="$DSTUB:$PATH"; export PATH
AW_DEFAULTS="$TMPROOT/defaults"; export AW_DEFAULTS
rm -f "$AW_DEFAULTS"

# 설정 파일이 없으면 아무 옵션도 붙지 않아야 합니다 (조용한 권한 상승 방지)
"$AW" run -n def-none -- agy -p=질문 >/dev/null 2>&1
fin def-none
check "설정 파일이 없으면 덧붙이지 않음" '-p=질문' "$("$AW" result def-none)"
has "꺼져 있음을 알려 줌" "$("$AW" defaults)" "적용 중인 기본 옵션이 없습니다"

# --init 로 켜기
"$AW" defaults --init >/dev/null 2>&1
made=$([ -f "$AW_DEFAULTS" ] && echo 만듦 || echo 안만듦)
printf 'myagent --keep\n' >> "$AW_DEFAULTS"
"$AW" defaults --init >/dev/null 2>&1
kept=$(grep -q 'myagent --keep' "$AW_DEFAULTS" && echo 그대로 || echo 덮어씀)
"$AW" defaults --init --force >/dev/null 2>&1
check "defaults --init 이 파일을 만들고, 다시 하면 안 덮어쓰고, --force 면 덮어씀" "만듦 그대로 덮어씀" \
  "$made $kept $(grep -q 'myagent --keep' "$AW_DEFAULTS" && echo 그대로 || echo 덮어씀)"

out=$("$AW" run -n def-agy -- agy -p=질문 2>&1)
# 모델을 직접 고르면 모델 줄만 빠지고 권한 줄은 남습니다
"$AW" run -n def-agy-model -- agy -p=질문 --model gemini-3.1-pro-high >/dev/null 2>&1
# 첫 옵션이 아니어도 겹치면 그 줄이 빠집니다. agy 는 gemini-3.8-flash-high 와 --effort low 가 부딪칩니다 (실측).
"$AW" run -n def-agy-effort -- agy -p=질문 --effort=low >/dev/null 2>&1
# 프롬프트에 옵션 이름이 들어 있어도 옵션으로 치지 않습니다
"$AW" run -n def-agy-prompt -- agy '-p=--model 을 설명해줘' '--model 뒤에 공백' >/dev/null 2>&1
# kiro-cli: 권한, 모델, 엔진이 따로 붙습니다. 기본 엔진(v2)은 --model 을 무시해서 v3 가 필요합니다 (실측).
"$AW" run -n def-kiro -- kiro-cli chat 질문 >/dev/null 2>&1
# --v2 는 --agent-engine 과 같이 주면 kiro-cli 가 오류를 냅니다 (실측). 같은 옵션으로 칩니다.
"$AW" run -n def-kiro-v2 -- kiro-cli chat --v2 -a 질문 >/dev/null 2>&1
"$AW" run -n def-kiro-m -- kiro-cli chat --model=claude-sonnet-5 질문 >/dev/null 2>&1
"$AW" run -n def-claude -- claude -p 질문 >/dev/null 2>&1
# claude 는 모델과 수준을 따로 둡니다. 모델만 바꾸면 수준은 남고, 수준만 바꾸면 모델이 남습니다.
"$AW" run -n def-claude-m -- claude -p 질문 --model sonnet >/dev/null 2>&1
"$AW" run -n def-claude-e -- claude -p 질문 --effort low >/dev/null 2>&1
"$AW" run -n def-user -- claude -p 질문 --permission-mode acceptEdits >/dev/null 2>&1
# devin 은 승인 우회와 작업 공간 신뢰 검사 끄기를 한 줄에 같이 둡니다.
# -w 가 만드는 worktree 는 실행 시점에 생기는 경로라 미리 신뢰 등록을 할 수 없습니다.
"$AW" run -n def-devin -- devin -p 질문 >/dev/null 2>&1
# 줄 단위 판단이라, 그 줄의 첫 옵션을 직접 주면 줄 전체가 빠집니다 (문서화된 주의할 점).
"$AW" run -n def-devin-own -- devin -p 질문 --permission-mode smart >/dev/null 2>&1
"$AW" run -n def-devin-model -- devin -p 질문 --model claude-opus-5-5-high >/dev/null 2>&1
"$AW" run -n def-off --no-defaults -- agy -p=질문 >/dev/null 2>&1
fin def-agy def-agy-model def-agy-effort def-agy-prompt def-kiro def-kiro-v2 def-kiro-m def-claude def-claude-m def-claude-e \
  def-user def-devin def-devin-own def-devin-model def-off
has "기본 옵션을 붙였다고 알려 줌" "$out" "기본 옵션이 붙었습니다"
check "agy: 권한 우회와 기본 모델이 붙음 (줄마다 한 묶음). 직접 준 --model, 줄의 둘째 옵션(--effort=값)과 겹치는 줄만 빠지고, 프롬프트 속 옵션 이름은 옵션이 아님" \
  "$(printf -- '-p=질문\n--dangerously-skip-permissions\n--model\ngemini-helium\n--effort\nhigh')
---
$(printf -- '-p=질문\n--model\ngemini-3.1-pro-high\n--dangerously-skip-permissions')
---
$(printf -- '-p=질문\n--effort=low\n--dangerously-skip-permissions')
---
$(printf -- '-p=--model 을 설명해줘\n--model 뒤에 공백\n--dangerously-skip-permissions\n--model\ngemini-helium\n--effort\nhigh')" \
  "$("$AW" result def-agy)
---
$("$AW" result def-agy-model)
---
$("$AW" result def-agy-effort)
---
$("$AW" result def-agy-prompt)"
check "kiro-cli: 권한, 모델, 엔진이 붙음. --v2 면 엔진 줄, -a 면 권한 줄이 빠지고, 모델을 직접 줘도 엔진 줄은 남음" \
  "$(printf -- 'chat\n질문\n--trust-all-tools\n--model\nclaude-opus-5.5\n--agent-engine\nv3')
---
$(printf -- 'chat\n--v2\n-a\n질문\n--model\nclaude-opus-5.5')
---
$(printf -- 'chat\n--model=claude-sonnet-5\n질문\n--trust-all-tools\n--agent-engine\nv3')" \
  "$("$AW" result def-kiro)
---
$("$AW" result def-kiro-v2)
---
$("$AW" result def-kiro-m)"
check "claude: 값이 딸린 옵션도 온전히 (모델과 수준도). 모델만 바꿔도 xhigh, 수준만 바꿔도 Opus 는 남고, 직접 준 권한이면 그 줄만 빠짐" \
  "$(printf -- '-p\n질문\n--permission-mode\nbypassPermissions\n--model\nclaude-opus-5-5\n--effort\nxhigh')
---
$(printf -- '-p\n질문\n--model\nsonnet\n--permission-mode\nbypassPermissions\n--effort\nxhigh')
---
$(printf -- '-p\n질문\n--effort\nlow\n--permission-mode\nbypassPermissions\n--model\nclaude-opus-5-5')
---
$(printf -- '-p\n질문\n--permission-mode\nacceptEdits\n--model\nclaude-opus-5-5\n--effort\nxhigh')" \
  "$("$AW" result def-claude)
---
$("$AW" result def-claude-m)
---
$("$AW" result def-claude-e)
---
$("$AW" result def-user)"
check "devin: 신뢰 검사 끄기와 기본 모델(SWE-2)까지 붙음. 줄의 첫 옵션을 직접 주면 줄째 빠지고, --model 을 주면 SWE-2 는 안 붙음" \
  "$(printf -- '-p\n질문\n--permission-mode\ndangerous\n--respect-workspace-trust\nfalse\n--model\nswe-2-max')
---
$(printf -- '-p\n질문\n--permission-mode\nsmart\n--model\nswe-2-max')
---
$(printf -- '-p\n질문\n--model\nclaude-opus-5-5-high\n--permission-mode\ndangerous\n--respect-workspace-trust\nfalse')" \
  "$("$AW" result def-devin)
---
$("$AW" result def-devin-own)
---
$("$AW" result def-devin-model)"
check "--no-defaults 로 끌 수 있음" '-p=질문' "$("$AW" result def-off)"

printf 'myagent --yolo --quiet\n' >> "$AW_DEFAULTS"
"$AW" run -n def-custom -- myagent 작업 >/dev/null 2>&1
fin def-custom
has_each "aw defaults 가 적용 중인 표를 보여 주고, 권장값에 devin 신뢰 검사 끄기가 들어 있음" "$("$AW" defaults)" "dangerously-skip-permissions" \
  "$(cat "$AW_DEFAULTS")" "--respect-workspace-trust false"
# 같은 옵션을 여러 줄에 적으면 앞 줄만 붙습니다 (앞 줄이 붙인 것도 이미 있는 것으로 봄)
printf 'myagent --dup 1\nmyagent --dup 2\n' >> "$AW_DEFAULTS"
"$AW" run -n def-dup -- myagent 작업 >/dev/null 2>&1
fin def-dup
check "사용자가 새 에이전트를 추가할 수 있음, 같은 옵션이 여러 줄이면 앞 줄만" "$(printf '작업\n--yolo\n--quiet|작업\n--yolo\n--quiet\n--dup\n1')" \
  "$("$AW" result def-custom)|$("$AW" result def-dup)"

# 읽기: aw defaults get
"$AW" defaults --init --force >/dev/null 2>&1
check "get <명령>: 묶음을 한 줄에 하나씩, <옵션>: 그 옵션이 든 묶음만 (kiro-cli 의 --v3 는 --agent-engine), 인자 없으면 적용될 줄 전부, 없는 명령은 빈 출력" \
  "$(printf -- '--dangerously-skip-permissions\n--model gemini-helium --effort high')|--model claude-opus-5.5|--agent-engine v3|agy --dangerously-skip-permissions|" \
  "$("$AW" defaults get agy)|$("$AW" defaults get kiro-cli --model)|$("$AW" defaults get kiro-cli --v3)|$("$AW" defaults get | head -1)|$("$AW" defaults get nobody)"

# 바꾸기: aw defaults set / unset
out=$("$AW" defaults set agy --model gemini-3.1-pro-high)
has_all "set: 바꾼 줄을 보여 주고, 옵션이 겹치는 줄을 제자리에서 바꾸고, 주석은 그대로" "$out
$("$AW" defaults get agy)
comment=$(grep -q '^# 모델:' "$AW_DEFAULTS" && echo 그대로 || echo 지워짐)" "- agy --model gemini-helium --effort high" \
  "$(printf -- '--dangerously-skip-permissions\n--model gemini-3.1-pro-high')" "comment=그대로"
"$AW" run -n def-set -- agy -p=질문 >/dev/null 2>&1
fin def-set
check "set 한 값이 다음 워커에 붙음" \
  "$(printf -- '-p=질문\n--dangerously-skip-permissions\n--model\ngemini-3.1-pro-high')" "$("$AW" result def-set)"
has_all "set: 같은 줄이면 그대로라고 알리고, 값만 바꾼 줄은 빠진 권장값으로 안 봄" "$("$AW" defaults set agy --model gemini-3.1-pro-high)
missing=$("$AW" defaults | sed -n '/권장값 중/,$p' | grep -c 'agy --model')" "그대로" "missing=0"
"$AW" defaults set kiro-cli --v2 >/dev/null 2>&1
has_all "set: 별칭(--v2)도 겹치는 줄(--agent-engine v3)을 바꾸고, 그 줄도 빠진 권장값으로 안 봄" "get=$("$AW" defaults get kiro-cli --agent-engine)
$("$AW" defaults | sed -n '/권장값 중/,$p')" "get=--v2" "!kiro-cli --agent-engine"
"$AW" defaults set myagent --new 1 >/dev/null 2>&1
last=$(tail -1 "$AW_DEFAULTS")
printf 'myagent --x 1\nmyagent --y 2\n' >> "$AW_DEFAULTS"
"$AW" defaults set myagent --x 9 --y 9 >/dev/null 2>&1
check "set: 겹치는 줄이 없으면 끝에 넣고, 여럿이면 하나로" "$(printf -- 'myagent --new 1|--new 1\n--x 9 --y 9')" "$last|$("$AW" defaults get myagent)"
cp "$AW_DEFAULTS" "$TMPROOT/defaults.before"
took=''
"$AW" defaults set agy --model '공백 있는 값' >/dev/null 2>&1 && took="$took [공백 든 값]"
"$AW" defaults set agy model >/dev/null 2>&1 && took="$took [- 없는 옵션]"
[ "$(cat "$AW_DEFAULTS")" = "$(cat "$TMPROOT/defaults.before")" ] || took="$took (파일이 바뀜)"
check "set: 공백 든 값과 - 로 시작하지 않는 옵션은 거절하고 파일을 안 건드림" "" "$took"
"$AW" defaults unset agy --model >/dev/null 2>&1
u1=$("$AW" defaults get agy)
"$AW" defaults unset kiro-cli >/dev/null 2>&1
check "unset <명령> <옵션>: 그 줄만, <명령>: 그 명령의 줄 전부, 뺄 게 없으면 알림" "--dangerously-skip-permissions||뺄줄없음" \
  "$u1|$("$AW" defaults get kiro-cli)|$("$AW" defaults unset kiro-cli | grep -q '뺄 줄이 없습니다' && echo 뺄줄없음)"
# 빠진 권장값을 알려 줌 (예전에 만든 파일에 새 권장값을 알리려고)
has_all "aw defaults 가 빠진 권장값을 알려 줌 (kiro-cli)" "$("$AW" defaults)" "권장값 중 이 파일에 없는 줄" "  kiro-cli --model claude-opus-5.5"
printf '# agy --model gemini-3.8-flash --effort high\n' >> "$AW_DEFAULTS"
hasnt "주석 처리한 권장 줄은 빠진 것으로 안 봄 (사용자가 끈 것)" "$("$AW" defaults | sed -n '/권장값 중/,$p')" "agy --model"
"$AW" defaults --init --force >/dev/null 2>&1
hasnt "권장값 그대로면 빠진 줄 안내가 없음" "$("$AW" defaults)" "권장값 중 이 파일에 없는 줄"
# 파일이 없을 때 set 은 권장값(권한 우회)을 켜지 않고 그 줄만 둡니다
rm -f "$AW_DEFAULTS"
"$AW" defaults set agy --model gemini-3.8-flash --effort low >/dev/null 2>&1
check "파일이 없으면 set 한 줄만 (권한 우회는 안 켬)" "agy --model gemini-3.8-flash --effort low" "$("$AW" defaults get)"
"$AW" clean --all >/dev/null 2>&1

# 설치 스크립트가 켜 주는지 / --no-defaults 로 건너뛰는지
IH="$TMPROOT/insthome"
inst_on() { # [install.sh 옵션...]  → 기본 옵션과 지시문을 켰는지
  rm -rf "$IH"; mkdir -p "$IH"
  (cd "$SRC_DIR" && env -u AW_DEFAULTS -u AW_BRIEF HOME="$IH" XDG_CONFIG_HOME="$IH/.config" AW_PREFIX="$IH/bin" sh ./install.sh "$@" >/dev/null 2>&1)
  printf 'defaults=%s brief=%s' "$([ -f "$IH/.config/agent-worker/defaults" ] && echo 켬 || echo 안켬)" "$([ -f "$IH/.config/agent-worker/brief" ] && echo 켬 || echo 안켬)"
}
check "install.sh 가 기본 옵션과 지시문을 켜 줌, --no-defaults 와 --no-brief 는 그것만 안 켬" \
  "defaults=켬 brief=켬|defaults=안켬 brief=켬|defaults=켬 brief=안켬" "$(inst_on)|$(inst_on --no-defaults)|$(inst_on --no-brief)"
AW_DEFAULTS="$NO_DEFAULTS"

head_ "13. 도움말"
# 글귀가 아니라 모양을 봅니다: 개요가 짧고, 주제마다 오류 없이 뜨며 그 주제의 명령을 다루고, 열쇠가 되는 옵션이 있는지.
h=$("$AW" help)
has_all "개요에 주요 명령과 wait 종료 코드" "$h" "aw run" "aw wait" "wait 종료 코드" "running / done"
lines=$(printf '%s\n' "$h" | wc -l)
if [ "$lines" -lt 60 ]; then ok "개요가 짧음 (${lines}줄)"; else ng "개요가 너무 김 (${lines}줄)"; fi
bad=''
for tk in "agents:aw run" "defaults:aw defaults" "files:$AW_HOME" "limits:aw run" "peek:aw peek" "follow:aw follow" "brief:aw brief" \
          "pick:aw pick" "models:aw models" "gateway:aw gateway" "resume:aw resume" "profile:aw profile"; do
  t=${tk%%:*}; out=$("$AW" help "$t" 2>&1) || bad="$bad $t(코드)"
  case "$out" in *"${tk#*:}"*) ;; *) bad="$bad $t(${tk#*:} 없음)" ;; esac
  case "$h" in *"aw help $t"*) ;; *) bad="$bad $t(개요에 안내 없음)" ;; esac
done
check "aw help <주제> 가 모두 뜨고, 그 주제의 명령을 다루고, 개요가 가리킴" "" "$bad"
bad=''
for sub in brief peek follow watch wait skill setup resume run pick; do "$AW" $sub --help >/dev/null 2>&1 || bad="$bad $sub"; done
check "aw <명령> --help 가 모두 뜸" "" "$bad"
if "$AW" help nosuchtopic >/dev/null 2>&1; then ng "없는 주제를 받아들임"; else ok "없는 주제는 0이 아닌 코드"; fi
has_all "brief 주제: 끄는 법과 켜는 법" "$("$AW" help brief)" --no-brief AW_NO_BRIEF "brief --init"
has_all "peek 주제: watch, --idle, AW_QUIET" "$("$AW" help peek)" "aw watch" "--idle" AW_QUIET
case "$("$AW" wait --help)" in *"3 "*"--idle"*) ok "aw wait --help 에 코드 3 과 --idle" ;; *) ng "aw wait --help 에 코드 3 설명 없음" ;; esac
has "aw peek --help 가 자세한 도움말을 가리킴" "$("$AW" peek --help)" "aw help peek"
case "$("$AW" help agents)" in *"kiro-cli chat"*"--agent-engine v3"*) ok "agents 주제에 kiro-cli 와 엔진 주의할 점" ;; *) ng "agents 주제에 kiro-cli 없음" ;; esac
# 파일로 프롬프트 넣는 법은 에이전트마다 다릅니다. 다 적혀 있어야 하고, devin 은 -f 가 아니라 --prompt-file 입니다.
has_all "limits 주제에 에이전트마다 파일 입력법" "$("$AW" help limits)" claude agy codex devin kiro-cli --prompt-file

head_ "14. 다른 셸에서 호출"
for s in bash zsh; do
  command -v "$s" >/dev/null 2>&1 || { skip 1 "$s 없음"; continue; }
  out=$("$s" -c "AW_HOME='$AW_HOME' '$AW' run -n from-$s -- echo 안녕 >/dev/null 2>&1; AW_HOME='$AW_HOME' '$AW' wait from-$s >/dev/null 2>&1; AW_HOME='$AW_HOME' '$AW' result from-$s" 2>&1)
  check "$s 에서 호출" 안녕 "$out"
done

head_ "15. 세션 이어하기"
RSTUB="$TMPROOT/rstub"
mkdir -p "$RSTUB"
# JSON 을 내놓는 에이전트 셋 (필드 이름이 제각각인 것까지 흉내)
printf '#!/bin/sh\nprintf "{\\"session_id\\":\\"SID1\\",\\"result\\":\\"ok\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RSTUB/claude"
printf '#!/bin/sh\nprintf "{\\"conversation_id\\":\\"CID1\\",\\"response\\":\\"ok\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RSTUB/agy"
printf '#!/bin/sh\nprintf "{\\"thread_id\\":\\"TID1\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RSTUB/codex"
# devin 은 텍스트만 내놓습니다 (세션 ID 를 못 뽑는 쪽)
printf '#!/bin/sh\necho 텍스트만\nprintf "%%s\\n" "$@" >&2\n' > "$RSTUB/devin"
# kiro-cli stream-json 은 모든 사건에 sessionId(낙타 표기)를 싣습니다 (실측)
printf '#!/bin/sh\nprintf "{\\"type\\":\\"metadata\\",\\"data\\":{\\"sessionId\\":\\"KSID1\\"}}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RSTUB/kiro-cli"
chmod +x "$RSTUB"/*
PATH="$RSTUB:$PATH"; export PATH
AW_DEFAULTS="$TMPROOT/rdefaults"; export AW_DEFAULTS
printf 'claude --permission-mode bypassPermissions\ncodex --sandbox workspace-write\n' > "$AW_DEFAULTS"
"$AW" clean --all >/dev/null 2>&1

# 세션 ID 를 찾아 meta 에 적는가
"$AW" run -n r-claude -- claude -p --output-format json 원래 >/dev/null 2>&1
"$AW" wait r-claude >/dev/null 2>&1
before=$(sed -n 's/^session=//p' "$AW_HOME/workers/r-claude/meta")
st=$(case "$("$AW" status r-claude)" in (*SID1*) echo SID1 ;; esac)
check "세션 ID: meta 에는 아직 없고 (찾기는 처음 볼 때), aw status 가 보여 주며 meta 에 적어 둠, list --json 에 session 필드" \
  "|SID1|SID1|있음" "$before|$st|$(sed -n 's/^session=//p' "$AW_HOME/workers/r-claude/meta")|$(case "$("$AW" list --json)" in (*'"session":"SID1"'*) echo 있음 ;; esac)"

# 에이전트별 argv
"$AW" resume r-claude -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-claude-r1 >/dev/null 2>&1
check "claude: --resume 을 붙이고 옛 프롬프트를 걷어냄" \
  "$(printf -- '--resume\nSID1\n-p\n--output-format\njson\n새프롬프트\n--permission-mode\nbypassPermissions')" \
  "$("$AW" errs r-claude-r1)"

"$AW" run -n r-agy -- agy --output-format json --model M -p=원래 >/dev/null 2>&1
"$AW" wait r-agy >/dev/null 2>&1
"$AW" resume r-agy -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-agy-r1 >/dev/null 2>&1
check "agy: --conversation 을 붙이고 -p= 를 갈아 끼움" \
  "$(printf -- '--conversation\nCID1\n--output-format\njson\n--model\nM\n-p=새프롬프트')" \
  "$("$AW" errs r-agy-r1)"

"$AW" run -n r-codex -- codex exec --json 원래 >/dev/null 2>&1
"$AW" wait r-codex >/dev/null 2>&1
"$AW" resume r-codex -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-codex-r1 >/dev/null 2>&1
check "codex: exec resume 으로 바꾸고 기본 옵션은 resume 앞에" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nTID1\n--json\n새프롬프트')" \
  "$("$AW" errs r-codex-r1)"
TUIOS_PANE_ID=p1 HERDR_PANE_ID=h1 "$AW" resume r-codex -n r-codex-pane -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-codex-pane >/dev/null 2>&1
has_all "이어하기도 pane 이름표(tuios, herdr)를 지우고 띄움" "$(cat "$AW_HOME/workers/r-codex-pane/launch.sh")" "unset TUIOS_PANE_ID" "unset HERDR_PANE_ID"

# codex 의 stdin 표식 '-' 는 새 프롬프트와 같이 있으면 안 됩니다
printf '사양\n' > "$TMPROOT/rspec.md"
"$AW" run -n r-cxf -f "$TMPROOT/rspec.md" -- codex exec --json - >/dev/null 2>&1
"$AW" wait r-cxf >/dev/null 2>&1
"$AW" resume r-cxf -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-cxf-r1 >/dev/null 2>&1
check "codex: stdin 표식 - 를 걷어냄" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nTID1\n--json\n새프롬프트')" \
  "$("$AW" errs r-cxf-r1)"
# 이어하기는 원래 워커가 쓴 모델로 잇고 기본 옵션의 모델 줄은 안 붙입니다 (27절). r-codex 는 모델 옵션 없이
# 돌았고 이 시험에는 세션 파일도 없어 모델을 모르니, 지금 기본값(gpt-d)을 붙이지 않고 그대로 잇습니다.
printf 'codex --sandbox workspace-write\ncodex --model gpt-d\n' > "$AW_DEFAULTS"
# 같은 세션(TID1)을 쓰는 워커가 돌면 이어하기를 거절하므로 하나씩 기다립니다
"$AW" resume r-codex -n r-codex-m -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-codex-m >/dev/null 2>&1
"$AW" run -n r-cxm -- codex exec --json -m mine 원래 >/dev/null 2>&1
"$AW" wait r-cxm >/dev/null 2>&1
"$AW" resume r-cxm -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-cxm-r1 >/dev/null 2>&1
"$AW" resume r-codex -n r-codex-nd --no-defaults -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-codex-nd >/dev/null 2>&1
check "codex 이어하기: 원래 모델을 모르면 지금 기본 모델도 안 붙고 (나머지 기본 옵션은 resume 앞에), 원래 모델(-m mine)은 그대로, --no-defaults 면 안 붙음" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nTID1\n--json\n새프롬프트')
---
$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nTID1\n--json\n--model\nmine\n새프롬프트')
---
$(printf -- 'exec\nresume\nTID1\n--json\n새프롬프트')" \
  "$("$AW" errs r-codex-m)
---
$("$AW" errs r-cxm-r1)
---
$("$AW" errs r-codex-nd)"
# --approve-for-me(auto 모드)는 --sandbox 와 같이 주면 codex 가 인자 충돌로 끝납니다 (실측). 샌드박스 줄만 빠지고
# 모델 줄은 남습니다. 이어하기는 resume 이 받지 않는 이 옵션들을 resume 앞으로 옮깁니다.
"$AW" run -n r-cxa -- codex exec --json --approve-for-me 원래 >/dev/null 2>&1
"$AW" wait r-cxa >/dev/null 2>&1
check "codex: --approve-for-me 면 --sandbox 줄만 빠짐" \
  "$(printf -- 'exec\n--json\n--approve-for-me\n원래\n--model\ngpt-d')" "$("$AW" errs r-cxa)"
"$AW" resume r-cxa -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-cxa-r1 >/dev/null 2>&1
"$AW" run -n r-cxs -- codex exec --json -s read-only 원래 >/dev/null 2>&1
"$AW" wait r-cxs >/dev/null 2>&1
"$AW" resume r-cxs -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-cxs-r1 >/dev/null 2>&1
has_all "codex 이어하기: --approve-for-me 와 직접 준 -s 값을 resume 앞으로 (--sandbox 는 안 붙음)" \
  "$("$AW" errs r-cxa-r1 | tr '\n' ' ')
$("$AW" errs r-cxs-r1 | tr '\n' ' ')" "exec --approve-for-me resume TID1 --json" "exec -s read-only resume TID1 --json" "!--sandbox"
printf 'claude --permission-mode bypassPermissions\ncodex --sandbox workspace-write\n' > "$AW_DEFAULTS"

# -f 로 돌린 워커는 인자에 프롬프트가 없으니 걷어낼 것도 없습니다
"$AW" run -n r-cf -f "$TMPROOT/rspec.md" -- claude -p --output-format json >/dev/null 2>&1
"$AW" wait r-cf >/dev/null 2>&1
"$AW" resume r-cf -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-cf-r1 >/dev/null 2>&1
check "-f 로 돌린 워커는 인자를 안 잃음" \
  "$(printf -- '--resume\nSID1\n-p\n--output-format\njson\n새프롬프트\n--permission-mode\nbypassPermissions')" \
  "$("$AW" errs r-cf-r1)"

# 이어하기를 또 이어해도 --resume 이 겹치지 않아야 합니다
"$AW" resume r-claude-r1 -- 세번째 >/dev/null 2>&1
"$AW" wait r-claude-r2 >/dev/null 2>&1
check "이어하기를 또 이어해도 --resume 이 하나, 새 프롬프트를 씀" \
  "$(printf -- '--resume\nSID1\n-p\n--output-format\njson\n세번째\n--permission-mode\nbypassPermissions')" \
  "$("$AW" errs r-claude-r2)"

# devin 은 세션 ID 가 없어 -c 로 갑니다
"$AW" run -n r-devin -- devin -p 원래 --model M >/dev/null 2>&1
"$AW" wait r-devin >/dev/null 2>&1
before=$(sed -n 's/^session=//p' "$AW_HOME/workers/r-devin/meta")
out=$("$AW" resume r-devin -- 이어서 2>&1)
"$AW" wait r-devin-r1 >/dev/null 2>&1
check "devin: 세션 ID 를 못 뽑으면 meta 에 안 적고, -c 로 간다고 알리며 -p 뒤에 프롬프트를 두고 -c 를 붙임" \
  "|-c 알림|$(printf -- '-p\n이어서\n-c\n--model\nM')" \
  "$before|$(case "$out" in (*"-c"*) echo '-c 알림' ;; esac)|$("$AW" errs r-devin-r1)"

# kiro-cli: chat 뒤에 --resume-id 를 붙이고, 맨 끝 프롬프트를 갈아 끼움
"$AW" run -n r-kiro -- kiro-cli chat --output-format stream-json 원래 >/dev/null 2>&1
"$AW" wait r-kiro >/dev/null 2>&1
ksid=$("$AW" list --json | sed -n 's/.*"name":"r-kiro","state":"done","exit":"0",.*"session":"\([^"]*\)".*/\1/p')
"$AW" resume r-kiro -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-kiro-r1 >/dev/null 2>&1
"$AW" resume r-kiro-r1 -- 세번째 >/dev/null 2>&1
"$AW" wait r-kiro-r2 >/dev/null 2>&1
check "kiro-cli: 이어하기를 또 이어해도 --resume-id 가 하나" 1 "$("$AW" errs r-kiro-r2 | grep -c -- '--resume-id')"
"$AW" run -n r-kiro-f -f "$TMPROOT/rspec.md" -- kiro-cli chat --output-format stream-json >/dev/null 2>&1
"$AW" wait r-kiro-f >/dev/null 2>&1
"$AW" resume r-kiro-f -- 새프롬프트 >/dev/null 2>&1
"$AW" wait r-kiro-f-r1 >/dev/null 2>&1
check "kiro-cli: sessionId 를 세션으로 찾고, chat --resume-id 를 붙이며 옛 프롬프트를 걷어냄 (-f 로 돌린 워커는 인자를 안 잃음)" \
  "KSID1|$(printf -- 'chat\n--resume-id\nKSID1\n--output-format\nstream-json\n새프롬프트')|$(printf -- 'chat\n--resume-id\nKSID1\n--output-format\nstream-json\n새프롬프트')" \
  "$ksid|$("$AW" errs r-kiro-r1)|$("$AW" errs r-kiro-f-r1)"
"$AW" run -n r-kiro-nochat -- kiro-cli --output-format stream-json 질문 >/dev/null 2>&1
"$AW" wait r-kiro-nochat >/dev/null 2>&1
if "$AW" resume r-kiro-nochat -- 이어서 >/dev/null 2>&1; then ng "chat 아닌 kiro-cli 를 이어함"; else ok "chat 으로 시작하지 않은 kiro-cli 는 거절"; fi

# 여러 줄 프롬프트: 줄마다 다른 인자로 쪼개지면 안 됩니다. 0.22.1 까지는 쪼개져 claude 가 첫 줄만 받았습니다.
# 가짜 에이전트가 인자 수와 각 인자를 <...> 로 감싸 남깁니다 (인자 안의 줄바꿈은 그대로 보임).
MLSTUB="$TMPROOT/mlstub"; mkdir -p "$MLSTUB"
for a in claude codex kiro-cli agy devin; do
  case "$a" in
    claude) sj='{\"session_id\":\"SID1\"}' ;; codex) sj='{\"thread_id\":\"TID1\"}' ;;
    kiro-cli) sj='{\"sessionId\":\"KSID1\"}' ;; agy) sj='{\"conversation_id\":\"CID1\"}' ;; devin) sj='텍스트만' ;;
  esac
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\nprintf "argc=%%s\\n" "$#" >&2\nprintf "<%%s>\\n" "$@" >&2\n' "$sj" > "$MLSTUB/$a"
  chmod +x "$MLSTUB/$a"
done
ml() { PATH="$MLSTUB:$PATH" "$AW" "$@"; }
ML1=$(printf '원래 첫 줄\n원래 둘째 줄')
ML2=$(printf '새 첫 줄\n- 항목 하나\n--verbose 는 글자\n\n---\n새 끝 줄')
ML3=$(printf '세번째 첫 줄\n세번째 끝')
ml run -n ml-c -- claude -p --output-format json "$ML1" >/dev/null 2>&1; ml wait ml-c >/dev/null 2>&1
ml resume ml-c -- "$ML2" >/dev/null 2>&1; ml wait ml-c-r1 >/dev/null 2>&1
ml resume ml-c-r1 -- "$ML3" >/dev/null 2>&1; ml wait ml-c-r2 >/dev/null 2>&1
check "claude: 여러 줄 새 프롬프트가 인자 하나로, 또 이어도 앞 프롬프트 조각이 안 남음, args.orig 는 따옴표로 감싼 그대로 (되읽으면 인자 7개)" \
  "$(printf 'argc=8\n<--resume>\n<SID1>\n<-p>\n<--output-format>\n<json>\n<%s>\n<--permission-mode>\n<bypassPermissions>' "$ML2")
---
$(printf 'argc=8\n<--resume>\n<SID1>\n<-p>\n<--output-format>\n<json>\n<%s>\n<--permission-mode>\n<bypassPermissions>' "$ML3")
---
7" \
  "$(ml errs ml-c-r1)
---
$(ml errs ml-c-r2)
---
$(eval "set -- $(cat "$AW_HOME/workers/ml-c-r1/args.orig")"; printf '%s' "$#")"
ml run -n ml-x -- codex exec --json "$ML1" >/dev/null 2>&1
ml run -n ml-k -- kiro-cli chat --output-format stream-json "$ML1" >/dev/null 2>&1
ml run -n ml-a -- agy --output-format json "-p=$ML1" >/dev/null 2>&1
ml run -n ml-d -- devin -p "$ML1" --model M >/dev/null 2>&1
fin ml-x ml-k ml-a ml-d
for w in ml-x ml-k ml-a ml-d; do ml resume "$w" -- "$ML2" >/dev/null 2>&1; done
fin ml-x-r1 ml-k-r1 ml-a-r1 ml-d-r1
check "codex·kiro-cli·agy(-p=)·devin(-p 뒤): 여러 줄 새 프롬프트가 인자 하나로" \
  "$(printf 'argc=7\n<exec>\n<--sandbox>\n<workspace-write>\n<resume>\n<TID1>\n<--json>\n<%s>' "$ML2")
---
$(printf 'argc=6\n<chat>\n<--resume-id>\n<KSID1>\n<--output-format>\n<stream-json>\n<%s>' "$ML2")
---
$(printf 'argc=5\n<--conversation>\n<CID1>\n<--output-format>\n<json>\n<-p=%s>' "$ML2")
---
$(printf 'argc=5\n<-p>\n<%s>\n<-c>\n<--model>\n<M>' "$ML2")" \
  "$(ml errs ml-x-r1)
---
$(ml errs ml-k-r1)
---
$(ml errs ml-a-r1)
---
$(ml errs ml-d-r1)"
ml run -n ml-s -- claude -p --output-format stream-json --verbose 원래 >/dev/null 2>&1; ml wait ml-s --timeout 20 >/dev/null 2>&1
ml resume ml-s -- "$ML2" >/dev/null 2>&1; ml wait ml-s-r1 --timeout 20 >/dev/null 2>&1
check "say 모드로 이으면 여러 줄 프롬프트가 inbox 첫 줄에 온전히" \
  '{"type":"user","message":{"role":"user","content":"새 첫 줄\n- 항목 하나\n--verbose 는 글자\n\n---\n새 끝 줄"}}' \
  "$(sed -n 1p "$AW_HOME/workers/ml-s-r1/inbox")"
# 0.22.1 까지의 기록 (args.orig 없이 cmd.orig 만, 앞 프롬프트가 줄마다 쪼개져 있음): 조각을 걷어냄
ml run -n ml-old -- claude -p --output-format json 원래 >/dev/null 2>&1; ml wait ml-old >/dev/null 2>&1
rm -f "$AW_HOME/workers/ml-old/args.orig"
printf '%s\n' claude --resume SID1 -p --add-dir /tmp --output-format json --verbose '이어서 할 일: 첫 줄' '- 항목' '' '--verbose 는 글자' '끝 줄' > "$AW_HOME/workers/ml-old/cmd.orig"
out=$(ml resume ml-old -- "$ML2" 2>&1); ml wait ml-old-r1 >/dev/null 2>&1
check "옛 기록: 쪼개진 앞 프롬프트 조각을 걷어내고 (옵션과 값은 남김) 걷어냈다고 알림" \
  "$(printf 'argc=11\n<--resume>\n<SID1>\n<-p>\n<--add-dir>\n</tmp>\n<--output-format>\n<json>\n<--verbose>\n<%s>\n<--permission-mode>\n<bypassPermissions>' "$ML2")|조각 5줄" \
  "$(ml errs ml-old-r1)|$(case "$out" in (*"조각 5줄"*) echo '조각 5줄' ;; esac)"
printf '%s\n' devin -p '첫 줄' '둘째 줄' -c --model M > "$AW_HOME/workers/ml-old/cmd.orig"
cp "$AW_HOME/workers/ml-old/cmd.orig" "$AW_HOME/workers/ml-old/cmd"; rm -f "$AW_HOME/workers/ml-old/args"
ml resume ml-old -n ml-old-d -- 새것 >/dev/null 2>&1; ml wait ml-old-d >/dev/null 2>&1
check "옛 기록 devin: -p 뒤 조각만 걷고 뒤 옵션은 남김" "$(printf 'argc=6\n<-p>\n<새것>\n<-r>\n<SID1>\n<--model>\n<M>')" "$(ml errs ml-old-d)"

# 오류 경로
printf '#!/bin/sh\necho 텍스트만\n' > "$RSTUB/plain"; chmod +x "$RSTUB/plain"
"$AW" run -n r-plain -- plain >/dev/null 2>&1
"$AW" run -n r-noexec -- codex --json 질문 >/dev/null 2>&1
"$AW" run -n r-run -- sleep 30 >/dev/null 2>&1
fin r-plain r-noexec
took=''
"$AW" resume r-plain -- 이어서 >/dev/null 2>&1 && took="$took [모르는 에이전트]"
"$AW" resume r-noexec -- 이어서 >/dev/null 2>&1 && took="$took [exec 아닌 codex]"
"$AW" resume r-run -- 이어서 >/dev/null 2>&1 && took="$took [실행 중]"
"$AW" stop r-run >/dev/null 2>&1
"$AW" resume r-claude >/dev/null 2>&1 && took="$took [프롬프트 없음]"
check "모르는 에이전트, exec 로 시작하지 않은 codex, 실행 중인 워커, 새 프롬프트가 없으면 거절 (받아들인 것)" "" "$took"
"$AW" clean --all >/dev/null 2>&1
AW_DEFAULTS="$NO_DEFAULTS"

head_ "16. 에이전트 스킬 (aw skill)"
SK="$SRC_DIR/skills/agent-worker/SKILL.md"
check "저장소의 SKILL.md 가 aw skill show 와 같음 (다르면: ./aw skill show > skills/agent-worker/SKILL.md)" \
  "$("$AW" skill show)" "$(cat "$SK")"
# agentskills.io 규격: name 은 폴더 이름과 같고, description 은 1~1024 자
fm=$(awk 'NR == 1 && $0 == "---" { on = 1; next } on && $0 == "---" { exit } on' "$SK")
desc=$(printf '%s\n' "$fm" | sed -n 's/^description: //p')
# 글자 수는 로캘과 무관하게 셉니다: UTF-8 이어지는 바이트(0x80~0xBF)를 빼고 셈
dlen=$(printf '%s' "$desc" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' ')
check "SKILL.md: name 은 폴더 이름, description 은 1~1024 자 ($dlen 자), version 은 aw 와 같음, 500 줄 미만" \
  "agent-worker|길이 맞음|$(sed -n 's/^AW_VERSION=//p' "$AW")|짧음" \
  "$(printf '%s\n' "$fm" | sed -n 's/^name: //p')|$([ "$dlen" -ge 1 ] && [ "$dlen" -le 1024 ] && echo '길이 맞음' || echo "$dlen 자")|$(printf '%s\n' "$fm" | sed -n 's/^  version: "\(.*\)"$/\1/p')|$([ "$(wc -l < "$SK")" -lt 500 ] && echo 짧음 || echo 김)"
# 스킬이 넘겨주는 도움말 주제가 실제로 있어야 합니다
bad=''
for topic in $(grep -o '`aw help [a-z]*`' "$SK" | sed 's/`aw help \(.*\)`/\1/' | sort -u); do
  "$AW" help "$topic" >/dev/null 2>&1 || bad="$bad $topic"
done
check "스킬이 가리키는 aw help 주제가 모두 있음 (없는 것)" "" "$bad"

# 에이전트가 있는지는 CLI(PATH) 나 설정 폴더로 봅니다. 실제 PATH 의 에이전트가 끼지 않게
# 가짜 bin 과 최소 PATH 로 돌립니다.
IH="$TMPROOT/skillhome"
fresh() { rm -rf "$IH"; mkdir -p "$IH/fakebin"; }
fake() { for f in "$@"; do printf '#!/bin/sh\n' > "$IH/fakebin/$f"; chmod +x "$IH/fakebin/$f"; done; }
awh() { env HOME="$IH" PATH="$IH/fakebin:/usr/bin:/bin" "$AW" "$@"; }
state_of_agent() { awh skill | awk -v a="$1" '$1 == a { print $3 ($4 == "버전" || $4 == "것" ? " " $4 : "") }'; }

fresh; mkdir -p "$IH/.claude"; fake codex
awh skill install >/dev/null 2>&1
check "설치된 claude(설정 폴더)에 넣음" "$("$AW" skill show)" "$(cat "$IH/.claude/skills/agent-worker/SKILL.md" 2>/dev/null)"
check "codex(CLI)는 ~/.agents 에 넣고 ~/.codex/skills 에는 안 넣음 (중복 방지), 없는 에이전트(agy, hermes)는 안 건드림, 상태표, 권한 644" \
  "agents=있음 codex=없음 없는것=그대로 claude=최신 agy=없음 644" \
  "agents=$([ -f "$IH/.agents/skills/agent-worker/SKILL.md" ] && echo 있음 || echo 없음) codex=$([ -e "$IH/.codex/skills/agent-worker" ] && echo 있음 || echo 없음) 없는것=$([ -e "$IH/.gemini" ] || [ -e "$IH/.hermes" ] && echo 만듦 || echo 그대로) claude=$(state_of_agent claude) agy=$(state_of_agent agy) $(stat -c %a "$IH/.claude/skills/agent-worker/SKILL.md" 2>/dev/null || stat -f %Lp "$IH/.claude/skills/agent-worker/SKILL.md")"

fresh; fake codex devin
n=$(awh skill install 2>&1 | grep -c 'agents/skills')
awh skill install agy >/dev/null 2>&1
awh skill install nobody >/dev/null 2>&1; rc=$?
check "codex 와 devin 이 같은 폴더면 한 번만, 이름으로 고르면 없는 에이전트(agy)에도 넣음, 모르는 에이전트는 거절" "1 넣음 거절" \
  "$n $([ -f "$IH/.gemini/config/skills/agent-worker/SKILL.md" ] && echo 넣음 || echo 안넣음) $([ "$rc" -ne 0 ] && echo 거절 || echo 받음)"

printf '추가된 줄\n' >> "$IH/.agents/skills/agent-worker/SKILL.md"
old=$(state_of_agent codex)
awh skill install >/dev/null 2>&1
check "고쳐진 우리 스킬은 옛 버전, 다시 넣으면 최신으로" "옛 버전|최신" "$old|$(state_of_agent codex)"

fresh; fake codex
awh skill install --dry-run >/dev/null 2>&1
dry=$([ -e "$IH/.agents" ] && echo 씀 || echo 안씀)
fresh
has_all "aw skill install --dry-run 은 쓰지 않음, 에이전트가 없으면 알리고 아무것도 안 함" "$(awh skill install 2>&1)
dry=$dry" "찾은 에이전트가 없습니다" "dry=안씀"

# 같은 이름의 남의 스킬은 덮어쓰지도, 빼지도 않음
fresh; fake codex; mkdir -p "$IH/.claude/skills/agent-worker"
printf -- '---\nname: agent-worker\ndescription: 남의 것\n---\n' > "$IH/.claude/skills/agent-worker/SKILL.md"
awh skill install >/dev/null 2>&1
check "남의 스킬은 덮어쓰지 않고 상태표에 남의 것" "description: 남의 것|남의 것" "$(sed -n 3p "$IH/.claude/skills/agent-worker/SKILL.md")|$(state_of_agent claude)"
mkdir -p "$IH/.agents/skills/agent-worker/references"; : > "$IH/.agents/skills/agent-worker/references/mine.md"
awh skill remove codex >/dev/null 2>&1
ours=$([ -e "$IH/.agents/skills/agent-worker/SKILL.md" ] && echo 남음 || echo 뺌)
awh skill remove >/dev/null 2>&1
check "aw skill remove 는 우리 스킬만 빼고, 사용자가 둔 다른 파일과 남의 스킬은 남김" "뺌 남음 남음" \
  "$ours $([ -f "$IH/.agents/skills/agent-worker/references/mine.md" ] && echo 남음 || echo 지움) $([ -f "$IH/.claude/skills/agent-worker/SKILL.md" ] && echo 남음 || echo 지움)"

# aw skill update: 이미 넣은 것만 새 버전으로, 새로 넣지는 않음
fresh; mkdir -p "$IH/.claude"; fake agy
awh skill install claude >/dev/null 2>&1
printf '추가된 줄\n' >> "$IH/.claude/skills/agent-worker/SKILL.md"
awh skill update >/dev/null 2>&1
awh skill install --ask < /dev/null >/dev/null 2>&1; rc=$?
check "update 는 옛 버전을 최신으로 하고 없는 곳에 새로 넣지 않음, --ask 는 터미널이 아니면 거절" "최신 없음 거절" \
  "$(state_of_agent claude) $(state_of_agent agy) $([ "$rc" -ne 0 ] && echo 거절 || echo 통과)"

# install.sh: 스킬은 묻고 넣음. 터미널이 없으면 새로 넣지 않고, 이미 넣은 것만 갱신
inst() { # [install.sh 옵션...]
  (cd "$SRC_DIR" && env -u AW_DEFAULTS -u AW_BRIEF HOME="$IH" XDG_CONFIG_HOME="$IH/.config" AW_PREFIX="$IH/bin" \
     PATH="$IH/fakebin:/usr/bin:/bin" sh ./install.sh "$@" >/dev/null 2>&1)
}
fresh; mkdir -p "$IH/.claude"; fake agy
inst
check "install.sh 는 터미널이 아니면 스킬을 새로 넣지 않고 aw 만 설치" "스킬없음 aw있음" \
  "$([ -e "$IH/.claude/skills" ] || [ -e "$IH/.gemini" ] && echo 스킬넣음 || echo 스킬없음) $([ -x "$IH/bin/aw" ] && echo aw있음 || echo aw없음)"
inst --skill
if [ -f "$IH/.claude/skills/agent-worker/SKILL.md" ] && [ -f "$IH/.gemini/config/skills/agent-worker/SKILL.md" ]; then
  ok "install.sh --skill 은 있는 에이전트마다 넣음"
else ng "install.sh --skill 이 빠뜨림"; fi
fresh; mkdir -p "$IH/.claude"; fake agy
inst --skill=agy
if [ -f "$IH/.gemini/config/skills/agent-worker/SKILL.md" ] && [ ! -e "$IH/.claude/skills" ]; then
  ok "install.sh --skill=agy 는 agy 에만 넣음"
else ng "install.sh --skill=agy 가 고른 대로 안 넣음"; fi
printf '추가된 줄\n' >> "$IH/.gemini/config/skills/agent-worker/SKILL.md"
inst
check "다시 설치하면 이미 넣은 스킬은 묻지 않고 새 버전으로, 안 고른 곳엔 넣지 않음" "최신 안넣음" \
  "$(state_of_agent agy) $([ -e "$IH/.claude/skills" ] && echo 넣음 || echo 안넣음)"
fresh; mkdir -p "$IH/.claude/skills/agent-worker"
awh skill install claude >/dev/null 2>&1; printf '추가된 줄\n' >> "$IH/.claude/skills/agent-worker/SKILL.md"
inst --no-skill
check "install.sh --no-skill 은 옛 버전도 건드리지 않음" "옛 버전" "$(state_of_agent claude)"
fresh; mkdir -p "$IH/.claude"
inst --dry-run
if [ -e "$IH/.claude/skills" ] || [ -e "$IH/bin/aw" ] || [ -e "$IH/.local/share/agent-worker" ]; then
  ng "install.sh --dry-run 이 무언가를 만듦"
else ok "install.sh --dry-run 은 아무것도 만들지 않음"; fi
fresh; mkdir -p "$IH/.claude" "$IH/.gemini/config/skills/agent-worker"; fake codex
printf -- '---\nname: agent-worker\ndescription: 남의 것\n---\n' > "$IH/.gemini/config/skills/agent-worker/SKILL.md"
inst --skill
# 제거는 이 시험의 설정 파일(AW_DEFAULTS 등)을 지우지 않게 AW_* 를 비우고 시험용 홈 아래로만 돌립니다.
uaw() { env -u AW_DEFAULTS -u AW_BRIEF -u AW_PICK -u AW_PICK_KEYFILE -u AW_CONFIG HOME="$IH" XDG_CONFIG_HOME="$IH/.config" \
          AW_HOME="$IH/awhome" AW_PREFIX="$IH/bin" PATH="$IH/fakebin:/usr/bin:/bin" "$@"; }
UREPO="$IH/repo"; mkdir -p "$UREPO"
(cd "$UREPO" && git init -q && git -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init)
uaw "$IH/bin/aw" run -n un-wt -d "$UREPO" -w feat/un -- true >/dev/null 2>&1
uaw "$IH/bin/aw" run -n un-long -- sleep 60 >/dev/null 2>&1
uaw "$IH/bin/aw" wait un-wt >/dev/null 2>&1
un_pid=$(cat "$IH/awhome/workers/un-long/pid" 2>/dev/null)
un_left() { [ -e "$IH/bin/aw" ] || [ -e "$IH/awhome" ] || [ -e "$IH/.config/agent-worker" ] \
              || [ -e "$IH/.claude/skills/agent-worker" ] || [ -e "$IH/.agents/skills/agent-worker" ]; }

kept() { [ -x "$IH/bin/aw" ] && [ -d "$IH/awhome/workers/un-wt" ] && [ -f "$IH/.claude/skills/agent-worker/SKILL.md" ] && echo 그대로 || echo 지움; }
has_all "uninstall --dry-run: 지울 것, 멈출 워커, worktree 와 남는 브랜치, 남길 남의 스킬을 보여 주기만 함" "$(uaw "$IH/bin/aw" uninstall --dry-run 2>&1)
files=$(kept)" "~/.config/agent-worker/defaults" "멈출 워커: un-long" "브랜치 feat/un 는 남고" "남김: ~/.gemini/config/skills/agent-worker" "files=그대로"

uaw "$IH/bin/aw" uninstall < /dev/null >/dev/null 2>&1; rc=$?
check "uninstall: 터미널이 아니고 --yes 가 없으면 코드 1, 지우지 않음" "1 그대로" "$rc $(kept)"

if [ -n "$tty_kind" ]; then
  un_tty() { printf '%s\n' "$1" | in_tty "env -u AW_DEFAULTS -u AW_BRIEF -u AW_PICK -u AW_PICK_KEYFILE -u AW_CONFIG HOME='$IH' XDG_CONFIG_HOME='$IH/.config' AW_HOME='$IH/awhome' AW_PREFIX='$IH/bin' PATH='$IH/fakebin:/usr/bin:/bin' sh '$IH/bin/aw' uninstall" 2>&1; }
  has_all "uninstall: 터미널이면 한 번 묻고, n 이면 지우지 않음" "$(un_tty n)
files=$(kept)" "모두 지울까요? [y/N]" "files=그대로"
fi

uaw "$IH/bin/aw" uninstall --yes >/dev/null 2>&1
check "uninstall --yes: 실행 파일·기록·설정·우리 스킬·worktree(.aw-worktrees)를 지우고 실행 중인 워커를 멈춤. 남의 스킬과 worktree 의 브랜치는 남김" \
  "지움 지움 멈춤 남의것남음 feat/un" \
  "$(un_left && echo 남음 || echo 지움) $([ -e "$UREPO/.aw-worktrees" ] && echo 남음 || echo 지움) $([ -n "$un_pid" ] && kill -0 "$un_pid" 2>/dev/null && echo 살아있음 || echo 멈춤) $([ -f "$IH/.gemini/config/skills/agent-worker/SKILL.md" ] && echo 남의것남음 || echo 남의것지움) $(git -C "$UREPO" branch --list feat/un --format='%(refname:short)')"
[ -n "$un_pid" ] && kill "$un_pid" 2>/dev/null

# 터미널에서 y 로 답하면 지움
if [ -n "$tty_kind" ]; then
  inst --no-skill
  un_tty y >/dev/null
  if [ -e "$IH/bin/aw" ]; then ng "uninstall: y 인데 안 지움"; else ok "uninstall: y 로 답하면 지움"; fi
else skip 2 "script 로 가상 터미널을 열 수 없어 대화형 제거 생략"
fi

# 저장소에서 돌리면(uninstall.sh, ./aw uninstall) 저장소의 aw 는 남기고 설치한 aw 를 지움
inst --skill
uaw sh "$SRC_DIR/uninstall.sh" --yes >/dev/null 2>&1
check "uninstall.sh 가 aw uninstall 로 모두 지우고 저장소의 aw 는 남김" "지움 남김" \
  "$(un_left && echo 남음 || echo 지움) $([ -f "$AW" ] && grep -q '^AW_VERSION=' "$AW" && echo 남김 || echo 지움)"
# 지운 뒤 다시 돌려도(이미 없음) 아무것도 만들지 않고 끝남
has_all "지울 것이 없으면 그렇게 알리고 기록 폴더를 만들지 않음" "$(uaw sh "$AW" uninstall --dry-run 2>&1)
awhome=$([ -e "$IH/awhome" ] && echo 만듦 || echo 없음)" "지울 것이 없습니다" "awhome=없음"
# 설치 위치의 aw 가 aw 가 아니면(같은 이름의 남의 파일) 지우지 않음
mkdir -p "$IH/bin"; printf '#!/bin/sh\necho mine\n' > "$IH/bin/aw"
uaw sh "$AW" uninstall --yes >/dev/null 2>&1
check "설치 위치의 남의 aw 는 지우지 않음" mine "$(sh "$IH/bin/aw")"

# 스킬을 못 넣어도(쓰기 권한 없음) aw 설치는 끝까지 가야 합니다. root 는 권한을 무시해 건너뜁니다.
if [ "$(id -u)" -ne 0 ]; then
  fresh; mkdir -p "$IH/.claude"; chmod 555 "$IH/.claude"
  inst --skill; rc=$?
  chmod 755 "$IH/.claude"
  if [ "$rc" -eq 0 ] && [ -x "$IH/bin/aw" ]; then ok "스킬을 못 넣어도 aw 설치는 끝까지 감"; else ng "스킬 실패가 설치를 깨뜨림 (코드 $rc)"; fi
else skip 1 "root 는 스킬 폴더의 쓰기 제한을 받지 않음"
fi

# curl ... | sh 경로: 옆에 aw 가 없으면 받아오고, 스킬은 그 aw 안에 들어 있음 (file:// 로 흉내)
if command -v curl >/dev/null 2>&1; then
  pipe_inst() { # [install.sh 옵션...]
    (cd "$IH/empty" && env -u AW_DEFAULTS -u AW_BRIEF HOME="$IH" XDG_CONFIG_HOME="$IH/.config" AW_PREFIX="$IH/bin" \
       PATH="$IH/fakebin:/usr/bin:/bin" AW_RAW_URL="file://$AW" sh -s -- "$@" < "$SRC_DIR/install.sh" >/dev/null 2>&1)
  }
  fresh; mkdir -p "$IH/empty" "$IH/.claude"
  pipe_inst
  first=$([ -x "$IH/bin/aw" ] && [ ! -e "$IH/.claude/skills" ] && echo aw만 || echo 이상함)
  pipe_inst --skill
  check "파이프 설치는 aw 만 넣고 스킬은 묻지 않고 넣지 않음, --skill 이면 스킬을 넣음" "aw만 스킬넣음" \
    "$first $([ -f "$IH/.claude/skills/agent-worker/SKILL.md" ] && echo 스킬넣음 || echo 스킬없음)"
  if [ -n "$tty_kind" ]; then
    # 파이프로 받은 스크립트도 터미널(/dev/tty)로 물어봄: claude 는 y, agy 는 그냥 Enter (기본 아니오)
    fresh; mkdir -p "$IH/empty" "$IH/.claude"; fake agy
    printf 'y\n\n' | in_tty "cd '$IH/empty' && env -u AW_DEFAULTS -u AW_BRIEF HOME='$IH' XDG_CONFIG_HOME='$IH/.config' AW_PREFIX='$IH/bin' PATH='$IH/fakebin:/usr/bin:/bin' AW_RAW_URL='file://$AW' sh < '$SRC_DIR/install.sh'" >/dev/null 2>&1
    check "파이프 설치도 터미널로 물음: y 로 고른 곳엔 넣고 그냥 Enter 면 넣지 않음 (기본 아니오)" "넣음 안넣음" \
      "$([ -f "$IH/.claude/skills/agent-worker/SKILL.md" ] && echo 넣음 || echo 안넣음) $([ -e "$IH/.gemini" ] && echo 넣음 || echo 안넣음)"
  else skip 1 "script 로 가상 터미널을 열 수 없어 대화형 파이프 설치 생략"
  fi
else
  skip 2 "curl 이 없어 파이프 설치 생략"
fi

head_ "17. 설치 점검 (aw setup)"
fresh; fake codex
out=$(env HOME="$IH" PATH="$IH/fakebin:/usr/bin:/bin" AW_DEFAULTS="$IH/defaults" "$AW" setup < /dev/null 2>&1)
has_all "점검 출력에 다섯 단계, 터미널이 아니면 아무것도 바꾸지 않음" "$out
changed=$([ -e "$IH/defaults" ] || [ -e "$IH/.agents" ] && echo 바꿈 || echo 그대로)" \
  "[1/5] 기본 옵션" "[2/5] 워커 지시문" "[3/5] 에이전트 CLI" "[4/5] 에이전트 스킬" "[5/5] PATH" "아무것도 바꾸지 않습니다" "changed=그대로"
if [ -n "$tty_kind" ]; then
  # 가상 터미널로 답을 넣습니다: 권한 옵션은 n, 스킬은 y
  fresh; fake codex
  printf 'n\nn\ny\n' | in_tty "env HOME='$IH' PATH='$IH/fakebin:/usr/bin:/bin' AW_DEFAULTS='$IH/defaults' AW_BRIEF='$IH/brief' '$AW' setup" >/dev/null 2>&1
  check "권한 옵션은 n 이면 켜지 않고, 스킬은 y 면 넣음" "안켬 넣음" \
    "$([ -e "$IH/defaults" ] && echo 켬 || echo 안켬) $([ -f "$IH/.agents/skills/agent-worker/SKILL.md" ] && echo 넣음 || echo 안넣음)"
  fresh; fake codex
  printf 'y\n\n\n' | in_tty "env HOME='$IH' PATH='$IH/fakebin:/usr/bin:/bin' AW_DEFAULTS='$IH/defaults' AW_BRIEF='$IH/brief' '$AW' setup" >/dev/null 2>&1
  check "권한 옵션은 y 면 켬, 새 스킬은 그냥 Enter 면 넣지 않음 (기본 아니오), 지시문은 그냥 Enter 면 켬 (기본 예)" "켬 안넣음 켬" \
    "$([ -f "$IH/defaults" ] && echo 켬 || echo 안켬) $([ -e "$IH/.agents" ] && echo 넣음 || echo 안넣음) $([ -f "$IH/brief" ] && echo 켬 || echo 안켬)"
  # 이미 넣은 스킬을 새 버전으로 바꾸는 건 기본 예
  fresh; fake codex
  awh skill install >/dev/null 2>&1; printf '추가된 줄\n' >> "$IH/.agents/skills/agent-worker/SKILL.md"
  printf '\n\n\n' | in_tty "env HOME='$IH' PATH='$IH/fakebin:/usr/bin:/bin' AW_DEFAULTS='$IH/defaults' AW_BRIEF='$IH/brief' '$AW' setup" >/dev/null 2>&1
  check "옛 버전은 그냥 Enter 면 최신으로 (기본 예)" 최신 "$(state_of_agent codex)"
else
  skip 3 "script 로 가상 터미널을 열 수 없어 대화형 점검 생략"
fi

head_ "18. 진행 상황 (aw peek / aw watch)"
# 도는 워커를 먼저 다 띄워 놓고 차례로 봅니다 (워커마다 기다리지 않게). 오래 쉬는 워커는 끝에 멈춥니다.

# claude 를 json 으로 띄우면 출력이 끝날 때까지 비어 있습니다. 도는 동안 claude 가
# sessions/<pid>.json 에 적는 세션 ID 로 대화 기록을 찾아 읽습니다.
fresh
cat > "$IH/fakebin/claude" <<'FAKE'
#!/bin/sh
mkdir -p "$HOME/.claude/sessions" "$HOME/.claude/projects/-work"
printf '{"pid":%s,"sessionId":"sess-123","cwd":"/work"}\n' "$$" > "$HOME/.claude/sessions/$$.json"
printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"src/login.ts"}}]}}' \
  > "$HOME/.claude/projects/-work/sess-123.jsonl"
printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"t9","name":"Read","input":{"file_path":"다른세션.ts"}}]}}' \
  > "$HOME/.claude/projects/-work/other-session.jsonl"
sleep 5
rm -f "$HOME/.claude/sessions/$$.json"
printf '%s\n' '{"type":"result","result":"끝","session_id":"sess-123"}'
FAKE
chmod +x "$IH/fakebin/claude"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n pk-cj --no-defaults -- claude -p --output-format json "로그인 고쳐줘" >/dev/null 2>&1
# 이 둘은 몇 초 뒤 끝나므로 띄운 바로 뒤에 봅니다
until_has 25 "src/login.ts" env HOME="$IH" "$AW" peek pk-cj
has_all "claude json: 도는 동안 그 워커의 대화 기록(pid 로 찾음)에서 활동을 읽고, 다른 세션 기록은 안 읽음" "$uh" \
  "claude 대화 기록에서" "src/login.ts" "!다른세션.ts"

# 에이전트는 명령을 따로 떼어 띄웁니다. 프로세스 그룹이 아니라 부모-자식으로 따라가야 보입니다.
"$AW" run -n pk-tree -- sh -c 'sh -c "sleep 37; true"; true' >/dev/null 2>&1
if command -v bash >/dev/null 2>&1; then
  "$AW" run -n pk-mcp -- bash -c '(exec -a "node kordoc mcp" sleep 37) & sleep 36; wait' >/dev/null 2>&1
  # kiro-cli v3 엔진은 처음부터 node .../acp-server.js 를 띄워 둡니다 (실측)
  "$AW" run -n pk-acp -- bash -c '(exec -a "node /k/kas/dist/server/acp-server.js --transport=stdio" sleep 37) & sleep 36; wait' >/dev/null 2>&1
fi

# 출력 형식 셋: 내용으로 알아보고 사람이 읽을 줄로 풉니다
cl='{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"테스트를 돌려 보겠습니다."},{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"npm test -- auth","description":"테스트"}}]}}'
"$AW" run -n pk-claude -- sh -c 'printf "%s\n" "$1" "$1"; sleep 30; true' sh "$cl" >/dev/null 2>&1
cx='{"type":"item.started","item":{"id":"item_1","type":"command_execution","command":"/usr/bin/zsh -lc '"'"'pytest -q'"'"'","status":"in_progress"}}
{"type":"item.completed","item":{"id":"item_2","type":"file_change","changes":[{"path":"/r/src/a.py","kind":"update"}],"status":"completed"}}
{"type":"item.completed","item":{"id":"item_3","type":"agent_message","text":"고쳤습니다"}}'
"$AW" run -n pk-codex -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$cx" >/dev/null 2>&1
ag='{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"go test ./..."}}}}'
"$AW" run -n pk-agy -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$ag" >/dev/null 2>&1
# kiro-cli stream-json (실측한 모양): tool_call 의 제목과 첫 입력값. tool_call_update 는 같은 호출이라 뺌
kr='{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"tool_call","toolCallId":"t1","title":"Creating a.txt","kind":"edit","rawInput":{"__tool_use_purpose":"a.txt 를 만듦","command":"create","path":"a.txt"}}}}
{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"tool_call_update","toolCallId":"t1","status":"completed","title":"Creating a.txt"}}}
{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"다 "}}}}
{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"했습니다"}}}}'
kf='{"type":"runFinished","data":{"sessionId":"K1","status":"success","stopReason":"end_turn","finalText":"다 했습니다","finalTextTruncated":false}}'
"$AW" run -n pk-kiro -- sh -c 'printf "%s\n" "$1"; sleep 4; printf "%s\n" "$2"' sh "$kr" "$kf" >/dev/null 2>&1
until_has 25 "말       다 했습니다" "$AW" peek pk-kiro
has_all "kiro-cli: 도구 호출의 제목과 입력, 아직 쓰는 중인 답 조각도 말로 이어 붙임, tool_call_update 는 따로 안 셈, JSON 은 날것으로 안 보임" "$uh
count=$(printf '%s\n' "$uh" | grep -c 'Creating a.txt')" "Creating a.txt a.txt 를 만듦" "말       다 했습니다" "count=1" '!"sessionUpdate"'

# agy·kiro-cli 는 답을 몇 글자씩 조각으로 보냅니다 (실측). 도구 호출·생각·단계 끝에서 끊어 말 한 줄로 이어 붙입니다.
kc='{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"예상 "}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"session_info_update","_meta":{"kiro":{"kind":"context_usage"}}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"소요: 약 7분\n"}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"tool_call","toolCallId":"t1","title":"Wait (1/2)","rawInput":{"command":"sleep 75"}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"1회차 완료, "}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"2회차 실행 중입니다."}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"생각"}}}}
{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"끝"}}}}
{"type":"runFinished","data":{"status":"success","stopReason":"end_turn","finalText":"예상 소요: 약 7분\n1회차 완료, 2회차 실행 중입니다.끝"}}'
# 답을 마지막 말로 고르는 건 kiro-cli 워커일 때만이라, 출력을 그대로 내는 가짜 kiro-cli 로 띄웁니다.
mkdir -p "$TMPROOT/kbin"; printf '%s\n' "$kc" > "$TMPROOT/kc.jsonl"
printf '#!/bin/sh\ncat "%s"\n' "$TMPROOT/kc.jsonl" > "$TMPROOT/kbin/kiro-cli"; chmod +x "$TMPROOT/kbin/kiro-cli"
PATH="$TMPROOT/kbin:$PATH" "$AW" run -n pk-kchunk --no-defaults -- kiro-cli chat --output-format stream-json 질문 >/dev/null 2>&1
ac='{"event":"step_update","step_update":{"step_index":1,"state":"ACTIVE","step_type":"agent_response","text_delta":"먼저 "}}
{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"보겠습니다\n"}}
{"event":"step_update","step_update":{"step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"ls"}}}}
{"event":"step_update","step_update":{"step_index":3,"state":"ACTIVE","step_type":"agent_response","text_delta":"다 "}}
{"event":"step_update","step_update":{"step_index":4,"state":"ACTIVE","step_type":"agent_response","text_delta":"새 단계"}}'
"$AW" run -n pk-achunk -- sh -c 'printf "%s\n" "$1"' sh "$ac" >/dev/null 2>&1

# 모르는 형식은 마지막 줄 그대로, 긴 줄은 UTF-8 글자를 자르지 않고 줄임
long=$(printf '가나다라마바사아자차카타파하%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)
"$AW" run -n pk-text -- sh -c 'echo "빌드 1단계"; echo "$1"; echo "빌드 2단계"; sleep 30; true' sh "$long" >/dev/null 2>&1
# 줄바꿈 없이 한 줄로 길게 쌓이는 텍스트(실측: devin)는 앞이 아니라 끝을 보여 줘야 합니다
oneline=$(printf '처음문장입니다. %.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20)
"$AW" run -n pk-oneline -- sh -c 'printf "%s" "$1"; printf "%s" "마지막문장"; sleep 30; true' sh "$oneline" >/dev/null 2>&1
# worktree 에서 바뀐 파일 수
"$AW" run -n pk-wt -d "$REPO" -w feat/pk -- sh -c 'printf "a\n" > new.txt; sleep 30; true' >/dev/null 2>&1
# 이름을 빼면 실행 중인 워커를 짧게, 끝난 워커는 빠짐
"$AW" run -n pk-long -- sh -c 'sleep 30; true' >/dev/null 2>&1
"$AW" run -n pk-done -- true >/dev/null 2>&1
# macOS 의 ps 는 etimes 가 없고 etime([[일-]시:]분:초) 만 줍니다. 그 경로를 가짜 ps 로 흉내 냅니다.
"$AW" run -n pk-mac -- sh -c 'sleep 30; true' >/dev/null 2>&1
# watch: 터미널이 아니면 지우지 않고 이어 쓰고, 다 끝나면 스스로 멈춤 (timeout 명령 없이)
"$AW" run -n pk-watch -- sh -c 'sleep 2; true' >/dev/null 2>&1
rm -f "$TMPROOT/watch.rc"
( "$AW" watch pk-watch -i 1 > "$TMPROOT/watch.out" 2>&1; echo $? > "$TMPROOT/watch.rc" ) &
wpid=$!


until_has 25 "지금 실행 중: sleep 37" "$AW" peek pk-tree
has "지금 도는 하위 명령이 보임" "$uh" "지금 실행 중: sleep 37"
if command -v bash >/dev/null 2>&1; then
  until_has 25 "sleep 36" "$AW" peek pk-mcp
  has_all "MCP 도우미는 지금 실행 중에서 빼고 진짜 명령은 보임" "$uh" "sleep 36" "!kordoc mcp"
  until_has 25 "sleep 36" "$AW" peek pk-acp
  has_all "kiro-cli 의 acp-server 는 지금 실행 중에서 빼고 진짜 명령은 보임" "$uh" "sleep 36" "!acp-server"
else skip 2 "bash 가 없어 exec -a 로 하위 명령 이름을 지정할 수 없음"
fi

until_has 25 "npm test -- auth" "$AW" peek pk-claude
has_all "claude: 도구 호출과 말, 같은 호출(같은 id)은 한 번만" "$uh
count=$(printf '%s\n' "$uh" | grep -c 'npm test')" "npm test -- auth" "테스트를 돌려 보겠습니다." "count=1"
until_has 25 "고쳤습니다" "$AW" peek pk-codex
has_all "codex: 명령 (셸 감싸기를 벗김), 바뀐 파일, 말" "$uh" "명령     pytest -q" "/r/src/a.py" "고쳤습니다"
until_has 25 "run_command go test ./..." "$AW" peek pk-agy
has "agy: 도구 단계" "$uh" "run_command go test ./..."

fin pk-kchunk pk-achunk
check "follow는 kiro-cli 말 조각을 이어 쓰고 생각 내용과 finalText 중복을 숨김" \
  "$(printf '예상 소요: 약 7분\n도구 Wait (1/2) sleep 75\n1회차 완료, 2회차 실행 중입니다.\n생각 중\n끝\npk-kchunk: done (종료 코드 0)')" \
  "$("$AW" follow pk-kchunk)"
printf '#!/bin/sh\ncat "%s"\n' "$TMPROOT/ac.jsonl" > "$TMPROOT/kbin/agy"; chmod +x "$TMPROOT/kbin/agy"
printf '%s\n' "$ac" > "$TMPROOT/ac.jsonl"
PATH="$TMPROOT/kbin:$PATH" "$AW" run -n fl-agy --no-acp -- agy --output-format stream-json -p=질문 >/dev/null 2>&1
fin fl-agy
has_all "follow는 agy의 단계별 조각과 도구를 구분" "$("$AW" follow fl-agy)" \
  "$(printf '먼저 보겠습니다\n도구 run_command ls\n다 \n새 단계')" '!"step_update"'
check "kiro-cli: 조각을 이어 붙이고 도구 호출·생각에서 끊음 (다른 사건은 건너뜀), 답은 진행 줄까지 붙은 finalText 가 아니라 마지막 말" \
  "$(printf '말       예상 소요: 약 7분\nWait (1/2) sleep 75\n말       1회차 완료, 2회차 실행 중입니다.\n말       끝')|답=끝" \
  "$("$AW" peek pk-kchunk -n 10 | sed -n '/최근 활동/,/답/p' | sed '1d;$d' | sed 's/^    //')|답=$(case "$("$AW" peek pk-kchunk)" in (*"답          : 끝"*) echo 끝 ;; esac)"
check "agy: 단계(step_index)마다, DONE 이나 도구 단계에서 끊음" \
  "$(printf '말       먼저 보겠습니다\nrun_command ls\n말       다\n말       새 단계')" \
  "$("$AW" peek pk-achunk -n 10 | sed -n '/최근 활동/,/결과/p' | sed '1d;$d' | sed 's/^    //')"

until_has 25 "빌드 2단계" "$AW" peek pk-text
utf8=있음; command -v iconv >/dev/null 2>&1 && { printf '%s\n' "$uh" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || utf8=깨짐; }
has_all "텍스트 출력은 마지막 줄들을 그대로, 긴 줄은 UTF-8 이 깨지지 않게 줄임표로 줄임" "$uh
utf8=$utf8" "빌드 2단계" "…" "utf8=있음"
until_has 25 "마지막문장" "$AW" peek pk-oneline
one=$uh; all=$("$AW" peek)
utf8=있음; command -v iconv >/dev/null 2>&1 && { printf '%s\n' "$all" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || utf8=깨짐; }
check "한 줄로 긴 텍스트는 끝(최신)을 보여 줌 (이름으로 볼 때, 짧게 볼 때도 UTF-8 이 안 깨지게)" "있음 있음 있음" \
  "$(case "$one" in (*마지막문장*) echo 있음 ;; (*) echo 없음 ;; esac) $(printf '%s\n' "$all" | grep -A2 '^pk-oneline' | grep -q 마지막문장 && echo 있음 || echo 없음) $utf8"
has_all "aw peek 은 실행 중인 워커를 보여 주고 끝난 워커는 뺌" "$all" "pk-long  running" "!pk-done"
"$AW" peek nobody >/dev/null 2>&1; rc=$?
has_all "끝난 워커를 이름으로 보면 결과 안내, 없는 워커는 거절" "$("$AW" peek pk-done)
rc=$rc" "aw result pk-done" "!rc=0"
until_has 25 "파일 1개 바뀜" "$AW" peek pk-wt
has "worktree 의 새 파일 수" "$uh" "파일 1개 바뀜 (새 파일 1개)"

mpid=$(cat "$AW_HOME/workers/pk-mac/pid")
mkdir -p "$TMPROOT/macps"
cat > "$TMPROOT/macps/ps" <<FAKE
#!/bin/sh
# 실제 macOS 처럼: 모르는 열이 있으면 오류와 함께 나머지 열로 출력하고 1 로 끝남
case "\$*" in *etimes*) echo "ps: etimes: keyword not found" >&2; printf '%s\n' "$mpid 1 sh -c sleep" "99999 $mpid make build"; exit 1 ;; esac
printf '%s\n' "$mpid 1 05:00 sh -c sleep" "99999 $mpid 1-02:03:04 make build"
FAKE
chmod +x "$TMPROOT/macps/ps"
out=$(PATH="$TMPROOT/macps:$PATH" "$AW" peek pk-mac)
has_all "etimes 가 없으면 etime 으로 (일-시:분:초 → 26h3m), etimes 로 밀린 출력은 쓰지 않음" "$out" "make build   (26h3m)" "!실행 중: build"

fin pk-kiro
has "kiro-cli: 끝나면 답은 이어 붙인 마지막 말 (text 조각이 아니라)" "$("$AW" peek pk-kiro)" "답          : 다 했습니다"
fin pk-cj
has_all "끝난 claude json 도 meta 의 세션 ID 로 기록을 찾고, 최종 답을 보여 주며, JSON 은 날것으로 안 보임" "$(env HOME="$IH" "$AW" peek pk-cj)" \
  "src/login.ts" "답          : 끝" '!"type":"result"'
i=0; while [ ! -f "$TMPROOT/watch.rc" ] && [ "$i" -lt 150 ]; do sleep 0.2; i=$((i + 1)); done
kill "$wpid" 2>/dev/null
has_all "watch 는 워커가 끝나면 0 으로 멈추고 끝났다고 알림" "$(cat "$TMPROOT/watch.out")
rc=$(cat "$TMPROOT/watch.rc" 2>/dev/null || echo 시간초과)" "모두 끝났습니다" "rc=0"
stop_all pk-tree pk-claude pk-codex pk-agy pk-text pk-oneline pk-wt pk-long pk-mac
[ -n "$(command -v bash)" ] && stop_all pk-mcp pk-acp
"$AW" clean >/dev/null 2>&1

head_ "19. 생각 중 / 조용함 (peek, wait --idle)"
# 18절처럼 도는 워커를 먼저 다 띄워 놓고 차례로 봅니다. 오래 쉬는 워커는 끝에 멈춥니다.
# claude stream-json: 생각하는 동안 몇 초마다 thinking_tokens 줄이 나옵니다 (실측)
fresh
cat > "$IH/fakebin/claude" <<'FAKE'
#!/bin/sh
printf '%s\n' '{"type":"system","subtype":"init","session_id":"s1"}' \
  '{"type":"system","subtype":"thinking_tokens","estimated_tokens":50,"estimated_tokens_delta":50}' \
  '{"type":"system","subtype":"thinking_tokens","estimated_tokens":1200,"estimated_tokens_delta":150}'
sleep 30
FAKE
chmod +x "$IH/fakebin/claude"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n th-claude --no-defaults -- claude -p --output-format stream-json --verbose "생각" >/dev/null 2>&1

# kiro-cli(v3): 생각 내용이 agent_thought_chunk 조각으로 출력에 흐릅니다 (실측)
cat > "$IH/fakebin/kiro-cli" <<'FAKE'
#!/bin/sh
printf '%s\n' '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"옛 생각"}}}}' \
  '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"중간 답"}}}}' \
  '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"abc"}}}}' \
  '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"session_info_update","_meta":{"kiro":{"kind":"context_usage"}}}}}' \
  '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"한글\"x"}}}}'
sleep 30
FAKE
chmod +x "$IH/fakebin/kiro-cli"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n th-kiro --no-defaults -- kiro-cli chat --output-format stream-json "생각" >/dev/null 2>&1

# codex: 출력은 조용하지만 자기 세션 파일에 추론 단계가 쌓입니다 (실측)
cat > "$IH/fakebin/codex" <<'FAKE'
#!/bin/sh
printf '%s\n' '{"type":"thread.started","thread_id":"T-abc-123"}' '{"type":"turn.started"}'
d="$HOME/.codex/sessions/2026/09/24"; mkdir -p "$d"
# 세션 파일은 마지막 명령(sleep 30)이 뜬 뒤에 씁니다. 그래야 마지막 활동의 출처가 이 파일입니다.
( sleep 2
  printf '%s\n' '{"timestamp":"t","type":"event_msg","payload":{"type":"user_message"}}' \
    '{"timestamp":"t","type":"response_item","payload":{"type":"reasoning","summary":[]}}' \
    '{"timestamp":"t","type":"event_msg","payload":{"type":"token_count"}}' \
    '{"timestamp":"t","type":"response_item","payload":{"type":"reasoning","summary":[]}}' \
    '{"timestamp":"t","type":"response_item","payload":{"type":"reasoning","summary":[]}}' > "$d/rollout-2026-T-abc-123.jsonl" ) &
sleep 30
FAKE
chmod +x "$IH/fakebin/codex"
env -u CODEX_HOME HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n th-codex --no-defaults -- codex exec --json "생각" >/dev/null 2>&1

# codex 출력의 앞 4096 바이트가 한글 가운데서 잘려도 스레드 ID 를 온전히 꺼냅니다. 예전에는 ID 뒤에
# 깨진 바이트가 붙어 세션 파일을 못 찾았고, gawk 가 Invalid multibyte data 경고를 냈습니다.
# 위의 가짜 codex 가 도는 동안 띄우므로 다른 폴더에 둡니다.
l1='{"type":"thread.started","thread_id":"T-mb-456"}'; l2='{"type":"turn.started"}'
pre='{"type":"item.completed","item":{"id":"i0","type":"agent_message","text":"'
pad=''; while [ $(( (4096 - ${#l1} - ${#l2} - 2 - ${#pre} - ${#pad}) % 3 )) -ne 1 ]; do pad="${pad}x"; done
ko=''; i=0; while [ "$i" -lt 1500 ]; do ko="${ko}가"; i=$((i + 1)); done
printf '%s\n%s\n%s%s%s"}}\n' "$l1" "$l2" "$pre" "$pad" "$ko" > "$IH/codex-mb.out"
mkdir -p "$IH/mbbin"
cat > "$IH/mbbin/codex" <<FAKE
#!/bin/sh
cat '$IH/codex-mb.out'
d="\$HOME/.codex/sessions/2026/09/29"; mkdir -p "\$d"
( sleep 2; printf '%s\n' '{"timestamp":"t","type":"response_item","payload":{"type":"reasoning","summary":[]}}' > "\$d/rollout-2026-T-mb-456.jsonl" ) &
sleep 30
FAKE
chmod +x "$IH/mbbin/codex"
env -u CODEX_HOME HOME="$IH" PATH="$IH/mbbin:$PATH" "$AW" run -n th-codex-mb --no-defaults -- codex exec --json "생각" >/dev/null 2>&1

# 텍스트 출력이 64KB 를 넘고 한글 가운데서 잘려도, 최근 출력과 예상 소요 시간을 읽습니다.
# 예전에는 GNU grep 이 깨진 첫 바이트를 보고 "binary file matches" 한 줄만 냈습니다.
"$AW" run -n mb-text -- sh -c 'i=0; while [ $i -lt 4000 ]; do echo "한글 진행 줄입니다."; i=$((i+1)); done; echo "예상 소요: 약 15분"; echo "마지막 줄입니다"; sleep 30' >/dev/null 2>&1

# 마지막 활동의 출처: 새로 뜬 하위 명령, 작업 폴더의 파일 변경
"$AW" run -n la-cmd -- sh -c 'sleep 2; sh -c "sleep 30; true"; true' >/dev/null 2>&1
"$AW" run -n la-file -d "$REPO" -w feat/la -- sh -c '(sleep 2; printf x > f.txt) & sleep 30; true' >/dev/null 2>&1

# 오래 조용하면 알림 (AW_QUIET 초)
"$AW" run -n q-quiet -- sh -c 'echo 시작; sleep 30; true' >/dev/null 2>&1
"$AW" run -n q-busy -- sh -c 'i=0; while [ $i -lt 30 ]; do echo "$i"; sleep 1; i=$((i+1)); done' >/dev/null 2>&1

# wait --idle: 조용하면 3 으로 돌아오고 워커는 그대로, 바쁘면 끝까지 기다림 (바쁜 쪽은 뒤에서 기다려 둠)
"$AW" run -n idle-w -- sh -c 'sleep 30; true' >/dev/null 2>&1
"$AW" run -n busy-w -- sh -c 'for i in 1 2 3 4 5 6; do echo "$i"; sleep 1; done' >/dev/null 2>&1
rm -f "$TMPROOT/busy.rc"
( "$AW" wait busy-w --idle 5 >/dev/null 2>&1; echo $? > "$TMPROOT/busy.rc" ) &

# 끝난 워커의 worktree 를 누군가 이어서 고쳐도, 그건 이 워커의 활동이 아닙니다
"$AW" run -n fin-wt -d "$REPO" -w feat/fin -- sh -c 'echo 끝' >/dev/null 2>&1

until_has 25 "생각 중     : 약 1200 토큰째" env HOME="$IH" "$AW" peek th-claude
has "claude: 생각 중 토큰 수" "$uh" "생각 중     : 약 1200 토큰째"
until_has 25 "생각 중     : 약 7자째" env HOME="$IH" "$AW" peek th-kiro
has_all "kiro-cli: 지금 이어지는 생각의 글자 수 (앞선 생각은 빼고, 사이 사건은 건너뜀), 생각 내용은 말로 안 보임" "$uh" "생각 중     : 약 7자째" "!abc"

# kiro-cli: 모델이 거절해 멈춰도 success·코드 0 입니다. 사유는 turn_end 에만 남습니다 (실측)
cat > "$IH/fakebin/kiro-cli" <<'FAKE'
#!/bin/sh
printf '%s\n' '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"The selected model cannot continue this conversation."}}}}' \
  '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"session_info_update","_meta":{"kiro":{"turnEnd":{"stopReason":"content_filtered"},"kind":"turn_end","stopReason":"content_filtered","stopDetails":{"refusal":{"category":"REASONING_EXTRACTION","explanation":"x"}}}}}}}' \
  '{"type":"runFinished","data":{"status":"success","stopReason":"end_turn","finalText":"The selected model cannot continue this conversation."}}'
FAKE
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n kr-refused --no-defaults -- kiro-cli chat --output-format stream-json "생각" >/dev/null 2>&1
"$AW" wait kr-refused --timeout 10 >/dev/null 2>&1
check "kiro-cli: 코드 0 이어도 거절이면 실패(1)로 남기고, 원래 코드와 사유를 meta 에" "1|agent_exit=0 fail_reason=model_refused" \
  "$(cat "$AW_HOME/workers/kr-refused/exit")|$(grep -E '^(agent_exit|fail_reason)=' "$AW_HOME/workers/kr-refused/meta" | tr '\n' ' ' | sed 's/ $//')"
out=$("$AW" peek kr-refused)
has_each "kiro-cli: status·wait 에 실패 사유, peek 은 거절로 멈췄다고 사유와 함께 (생각 빼내기면 지시문을 보라고)" \
  "$("$AW" status kr-refused)" "실패 사유: kiro-cli 는 코드 0 이었지만 모델이 거절해" \
  "$("$AW" wait kr-refused 2>&1)" "failed (종료 코드 1 — kiro-cli 는 코드 0 이었지만 모델이 거절해" \
  "$out" "주의        : 모델이 거절해 도중에 멈췄습니다 (content_filtered, REASONING_EXTRACTION)" "$out" "지시문(aw brief)"
printf '%s\n' '#!/bin/sh' "printf '%s\\n' '{\"type\":\"runFinished\",\"data\":{\"status\":\"success\",\"stopReason\":\"end_turn\",\"finalText\":\"정상 답\"}}'" > "$IH/fakebin/kiro-cli"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n kr-ok --no-defaults -- kiro-cli chat --output-format stream-json "질문" >/dev/null 2>&1
"$AW" wait kr-ok --timeout 10 >/dev/null 2>&1
has_all "kiro-cli: 정상으로 끝나면 코드 0 그대로, 답을 보이고 주의는 없음" "exit=$(cat "$AW_HOME/workers/kr-ok/exit")
$("$AW" peek kr-ok)" "exit=0" "답          : 정상 답" "!주의        :"
# --trust-all-tools 없이 쓰기·명령을 거부당해도 코드 0 → 실패로 (오류 출력의 [denied] 줄, 실측 그대로)
printf '%s\n' '#!/bin/sh' "printf '%s\\n' '{\"type\":\"runFinished\",\"data\":{\"status\":\"success\",\"stopReason\":\"end_turn\",\"finalText\":\"rejected\"}}'" \
  "echo '[denied] tool permission approval is not supported in non-interactive mode. Use --trust-all-tools to auto-approve.' >&2" > "$IH/fakebin/kiro-cli"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n kr-denied --no-defaults -- kiro-cli chat --output-format stream-json "쓰기" >/dev/null 2>&1
"$AW" wait kr-denied --timeout 10 >/dev/null 2>&1
has_each "kiro-cli: 도구 거부도 실패(1)로, status 에 사유, peek 이 알림" "exit=$(cat "$AW_HOME/workers/kr-denied/exit")" "exit=1" \
  "$("$AW" status kr-denied)" "쓰기·명령이 거부됨" "$("$AW" peek kr-denied)" "쓰기·명령이 거부됐습니다"
# 로그인 토큰이 풀려 오류로 끝나도 코드 0 (실측 2.24.1, 오류 출력에 Error: … (code -32603)) → 실패로
printf '%s\n' '#!/bin/sh' "echo 'Error: Internal error (code -32603): Encountered an error in the response stream: The bearer token included in the request is invalid. (request_id: x)' >&2" > "$IH/fakebin/kiro-cli"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n kr-autherr --no-defaults -- kiro-cli chat --output-format stream-json "질문" >/dev/null 2>&1
"$AW" wait kr-autherr --timeout 10 >/dev/null 2>&1
has_all "kiro-cli: 오류로 끝나면 코드 0 이어도 실패(1)로, 사유는 로그인" "exit=$(cat "$AW_HOME/workers/kr-autherr/exit")
$("$AW" status kr-autherr)" "exit=1" "오류로 끝남 (aw errs. 로그인이 풀렸으면 kiro-cli login)"
# 도구 호출이 failed 여도(테스트 실패 같은 정상 과정) 끝까지 했으면 성공
printf '%s\n' '#!/bin/sh' "printf '%s\\n' '{\"type\":\"sessionUpdate\",\"data\":{\"update\":{\"sessionUpdate\":\"tool_call_update\",\"status\":\"failed\"}}}' '{\"type\":\"runFinished\",\"data\":{\"status\":\"success\",\"stopReason\":\"end_turn\",\"finalText\":\"고침\"}}'" > "$IH/fakebin/kiro-cli"
env HOME="$IH" PATH="$IH/fakebin:$PATH" "$AW" run -n kr-toolfail --no-defaults -- kiro-cli chat --output-format stream-json "고쳐" >/dev/null 2>&1
# kiro-cli 가 아닌 명령은 출력에 같은 글이 있어도 그대로
"$AW" run -n kr-other -- sh -c "echo 'The selected model cannot continue this conversation'" >/dev/null 2>&1
"$AW" wait kr-toolfail kr-other --timeout 10 >/dev/null 2>&1
check "kiro-cli: 도구 호출 하나가 failed 여도 끝까지 했으면 코드 0, kiro-cli 가 아니면 코드를 바꾸지 않음" "0 0" \
  "$(cat "$AW_HOME/workers/kr-toolfail/exit") $(cat "$AW_HOME/workers/kr-other/exit")"

until_has 25 "추론 3단계" env -u CODEX_HOME HOME="$IH" "$AW" peek th-codex
has_all "codex: 세션 파일의 추론 단계 수, 세션 파일도 활동으로 침, 남은 JSON 사건 줄은 날것으로 안 보임" "$uh" "추론 3단계" "(codex 기록)" "!thread.started"
until_has 25 "추론 1단계" env -u CODEX_HOME HOME="$IH" "$AW" peek th-codex-mb
has_all "codex: 앞 4096 바이트가 한글 가운데서 잘려도 세션 파일을 찾고, 깨진 바이트로 awk 경고를 내지 않음" "$uh" "추론 1단계" "!multibyte"
until_has 25 "마지막 줄입니다" "$AW" peek mb-text
has_all "텍스트: 잘려도 binary file matches 없이 최근 출력의 마지막 줄과 예상 소요 시간을 읽음" "$uh" "마지막 줄입니다" "약 15분" "!binary file"

until_has 25 "(새 명령)" "$AW" peek la-cmd; la1=$uh
until_has 25 "(파일 변경)" "$AW" peek la-file
check "마지막 활동의 출처: 새로 뜬 명령, 작업 폴더의 파일 변경" "새 명령|파일 변경" \
  "$(case "$la1" in (*"(새 명령)"*) echo '새 명령' ;; esac)|$(case "$uh" in (*"(파일 변경)"*) echo '파일 변경' ;; esac)"
until_has 25 "조용함" env AW_QUIET=2 "$AW" peek q-quiet; qq=$uh
check "조용하면 조용함을 알리고, 계속 출력하면 조용함이 아님" "조용함 아님" \
  "$(case "$qq" in (*조용함*) echo 조용함 ;; (*) echo 아님 ;; esac) $(case "$(AW_QUIET=5 "$AW" peek q-busy)" in (*조용함*) echo 조용함 ;; (*) echo 아님 ;; esac)"

"$AW" wait idle-w --idle 2 >/dev/null 2>&1; rc=$?
state=$("$AW" list --json | sed -n 's/.*"name":"idle-w","state":"\([a-z]*\)".*/\1/p')
check "wait --idle: 조용하면 코드 3, 워커는 끊지 않음" "3 running" "$rc $state"
i=0; while [ ! -s "$TMPROOT/busy.rc" ] && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i + 1)); done
check "wait --idle: 계속 신호가 있으면 끝까지 (코드 0)" 0 "$(cat "$TMPROOT/busy.rc" 2>/dev/null)"

# 끝난 뒤 몇 초가 지나서 고침
fin fin-wt
fw_end=$(cat "$AW_HOME/workers/fin-wt/finished" 2>/dev/null || date +%s)
while [ "$(date +%s)" -le $((fw_end + 2)) ]; do sleep 0.2; done
: > "$REPO/.aw-worktrees/fin-wt/late.txt"
has_all "끝난 워커의 마지막 활동은 끝나기 전 것 (끝난 뒤의 파일 변경은 세지 않음)" "$("$AW" peek fin-wt)" "(출력)" "!(파일 변경)"
stop_all th-claude th-kiro th-codex th-codex-mb mb-text la-cmd la-file q-quiet q-busy idle-w
"$AW" clean >/dev/null 2>&1

head_ "20. 워커 지시문 (brief)"
fresh
# 가짜 에이전트: 받은 인자와 표준 입력을 그대로 찍습니다 (devin 은 --prompt-file 내용도)
for a in claude codex agy kiro-cli; do
  printf '%s\n' '#!/bin/sh' 'printf "[%s]\n" "$@"' 'cat' 'printf "%s\n" "{\"session_id\":\"S1\"}"' > "$IH/fakebin/$a"
done
cat > "$IH/fakebin/devin" <<'FAKE'
#!/bin/sh
printf '[%s]\n' "$@"
nxt=''
for a in "$@"; do
  [ "$nxt" = f ] && { echo "<파일>"; cat "$a"; }
  nxt=''
  case "$a" in --prompt-file) nxt=f ;; --prompt-file=*) echo "<파일>"; cat "${a#--prompt-file=}" ;; esac
done
FAKE
chmod +x "$IH/fakebin/"*
printf '# 이 줄은 안 붙음\n\n예상 소요를 먼저 적으세요.\n' > "$IH/brief"
B='예상 소요를 먼저 적으세요.'
bw() { env AW_BRIEF="$IH/brief" PATH="$IH/fakebin:$PATH" "$AW" "$@"; }
bres() { "$AW" wait "$1" >/dev/null 2>&1; "$AW" result "$1"; }

out=$(bw run -n br-claude --no-defaults -- claude -p "작업" 2>&1)
r=$(bres br-claude)
check "claude: 맨 끝 프롬프트 앞에 붙고 알림 ('#' 줄은 안 붙음), cmd.orig 에는 붙이기 전 인자" \
  "$(printf '[-p]\n[%s\n\n작업]' "$B")|알림|작업|#없음" \
  "$(printf '%s\n' "$r" | sed '$d')|$(case "$out" in (*"지시문이 붙었습니다"*) echo 알림 ;; esac)|$(tail -1 "$AW_HOME/workers/br-claude/cmd.orig")|$(case "$r" in (*"이 줄은 안 붙음"*) echo '#있음' ;; (*) echo '#없음' ;; esac)"
bw run -n br-agy-eq --no-defaults -- agy --output-format json -p='작업' >/dev/null 2>&1
bw run -n br-agy-sp --no-defaults -- agy -p '작업' --model m >/dev/null 2>&1
has_all "agy: -p= 값 앞, -p 다음 값 앞에 붙음" "$(bres br-agy-eq)
---
$(bres br-agy-sp | sed '$d')" "[-p=$B" "$(printf '[-p]\n[%s\n\n작업]\n[--model]\n[m]' "$B")"
bw run -n br-devin --no-defaults -- devin -p "작업" --model m >/dev/null 2>&1
printf '사양 내용\n' > "$TMPROOT/spec.md"
bw run -n br-devin-f --no-defaults -- devin -p --prompt-file "$TMPROOT/spec.md" >/dev/null 2>&1
has_all "devin: -p 다음 프롬프트 앞에 붙고, --prompt-file 은 지시문을 앞에 붙인 새 파일로 (원래 사양 파일은 그대로)" "$(bres br-devin)
---
$(bres br-devin-f | sed -n '/<파일>/,$p')
spec=$(cat "$TMPROOT/spec.md")" "[$B" "$(printf '<파일>\n%s\n\n사양 내용' "$B")" "spec=사양 내용"
bw run -n br-stdin --no-defaults -f "$TMPROOT/spec.md" -- claude -p >/dev/null 2>&1
bw run -n br-codex --no-defaults -f "$TMPROOT/spec.md" -- codex exec --json - >/dev/null 2>&1
check "-f 로 넣은 표준 입력 앞에 붙음 (claude, codex 의 -)" "$(printf '[-p]\n%s\n\n사양 내용' "$B")|붙음" \
  "$(bres br-stdin | sed '$d')|$(bres br-codex | grep -qF "$B" && echo 붙음)"
bw run -n br-kiro --no-defaults -- kiro-cli chat --output-format stream-json "작업" >/dev/null 2>&1
out=$(bw run -n br-kiro-none --no-defaults -- kiro-cli chat 2>&1)
bw run -n br-kiro-f --no-defaults -f "$TMPROOT/spec.md" -- kiro-cli chat --output-format stream-json >/dev/null 2>&1
has_all "kiro-cli: 맨 끝 프롬프트 앞과 -f 로 넣은 표준 입력 앞에 붙음, chat 을 프롬프트로 알지 않음" "$(bres br-kiro | sed '$d')
---
$(bres br-kiro-f)
none=$(case "$out" in (*"지시문이 붙었습니다"*) echo 붙음 ;; (*) echo 안붙음 ;; esac)" \
  "$(printf '[chat]\n[--output-format]\n[stream-json]\n[%s\n\n작업]' "$B")" "$(printf '%s\n\n사양 내용' "$B")" "none=안붙음"
bw run -n br-off --no-defaults --no-brief -- claude -p "작업" >/dev/null 2>&1
# macOS sh 에서는 함수 앞에 지정한 변수가 남습니다. 한 번만 쓸 값은 서브셸이나 env 로 격리합니다.
(AW_NO_BRIEF=1 bw run -n br-off2 --no-defaults -- claude -p "작업") >/dev/null 2>&1
env AW_BRIEF="$IH/없음" PATH="$IH/fakebin:$PATH" "$AW" run -n br-none --no-defaults -- claude -p "작업" >/dev/null 2>&1
check "--no-brief, AW_NO_BRIEF=1, 지시문 파일이 없으면 안 붙음" "$(printf '[-p]\n[작업]|[-p]\n[작업]|[-p]\n[작업]')" \
  "$(bres br-off | sed '$d')|$(bres br-off2 | sed '$d')|$(bres br-none | sed '$d')"
out=$(bw run -n br-other -- sh -c 'echo "$1"' sh "작업" 2>&1)
check "모르는 명령에는 붙이지 않고 인자는 그대로" "안붙음|작업" "$(case "$out" in (*"지시문이 붙었습니다"*) echo 붙음 ;; (*) echo 안붙음 ;; esac)|$(bres br-other)"
# 이어하기: 새 프롬프트에 한 번만 붙음 (옛 프롬프트와 옛 지시문은 걷어냄)
bw resume br-claude -- '다음' >/dev/null 2>&1
out=$(bres br-claude-r1)
has_all "이어하기는 새 프롬프트에 지시문을 한 번만 붙이고 옛 프롬프트는 안 남김" "$out
count=$(printf '%s\n' "$out" | grep -c "$B")" "$(printf '%s\n\n다음]' "$B")" "count=1" "!작업"

# aw brief
off=$(env AW_BRIEF="$IH/b2" "$AW" brief)
env AW_BRIEF="$IH/b2" "$AW" brief --init >/dev/null 2>&1
has_all "지시문이 없으면 꺼져 있다고 알리고, aw brief --init 은 예상 소요 시간을 묻는 권장값을 씀" "$off
---
$(env AW_BRIEF="$IH/b2" "$AW" brief)" "꺼져 있습니다" "---" "예상 소요"
printf '내 지시문\n' > "$IH/b2"; env AW_BRIEF="$IH/b2" "$AW" brief --init >/dev/null 2>&1
check "aw brief --init 은 있던 것을 덮어쓰지 않고, 권장 예시에는 숫자가 없음 (답으로 잘못 읽지 않게)" "내 지시문|약 N분" \
  "$(cat "$IH/b2")|$(env AW_BRIEF="$IH/b3" "$AW" brief | grep '예상 소요:' | grep -o '약 N분' | head -1)"
# 생각 과정을 적어 내라는 문장은 kiro-cli 가 생각 빼내기로 보고 거절합니다 (실측). 권장값에 없어야 하고,
# 예전 권장값을 쓰는 사람에게는 알립니다.
env AW_BRIEF="$IH/b4" "$AW" brief --init >/dev/null 2>&1
has_each "권장값에 생각 과정을 적으라는 문장이 없고, 새 권장값이면 예전 지시문 알림이 없음" "$(cat "$IH/b4")" "!생각하지 말고" \
  "$(env AW_BRIEF="$IH/b4" "$AW" brief)" "!주의:"
printf '%s\n' '작업이 5분 넘게 걸리면 몇 분마다 지금 하는 일을 한 줄로 적으세요. 오래 생각해야 할 때도 한 번에 다 생각하지 말고, 중간에 한 줄씩 진행을 남기며 이어 가세요.' > "$IH/b5"
has_each "예전 지시문이면 aw brief 와 aw brief --init 이 알림" "$(env AW_BRIEF="$IH/b5" "$AW" brief)" "aw brief --init --force" \
  "$(env AW_BRIEF="$IH/b5" "$AW" brief --init)" "생각 빼내기"

# 예상 소요 시간 읽기. 끝까지 기다려 보는 것은 eta-text 하나라 그것만 짧게 쉬고 나머지는 끝에 멈춥니다.
cl='{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"예상 소요: 약 10~20분\n시작합니다."}]}}'
"$AW" run -n eta-claude -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$cl" >/dev/null 2>&1
ag='{"event":"step_update","step_update":{"state":"ACTIVE","step_type":"agent_response","text_delta":"예상 소"}}
{"event":"step_update","step_update":{"state":"ACTIVE","step_type":"agent_response","text_delta":"요: 약 3"}}
{"event":"step_update","step_update":{"state":"ACTIVE","step_type":"agent_response","text_delta":"0분\n"}}'
"$AW" run -n eta-agy -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$ag" >/dev/null 2>&1
kc='{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"예상 소"}}}}
{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"요: 약 2"}}}}
{"type":"sessionUpdate","data":{"sessionId":"K1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"5분\\n"}}}}'
"$AW" run -n eta-kiro -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$kc" >/dev/null 2>&1
us='{"type":"user","message":{"role":"user","content":"예상 소요: 약 5분 이라고 적으세요"}}'
"$AW" run -n eta-user -- sh -c 'printf "%s\n" "$1"; sleep 30; true' sh "$us" >/dev/null 2>&1
"$AW" run -n eta-over -- sh -c 'echo "예상 소요: 약 1분"; sleep 30; true' >/dev/null 2>&1
"$AW" run -n eta-text -- sh -c 'echo "예상 소요: 약 15분"; echo "일하는 중"; sleep 3; true' >/dev/null 2>&1
until_has 25 "예상 소요   : 약 15분" "$AW" peek eta-text
has_all "텍스트 출력의 예상 소요를 읽고 경과와 견줌" "$uh" "예상 소요   : 약 15분" "지남)"
check "claude 말의 범위, agy·kiro-cli 의 조각난 답을 이어 붙여 읽음, 프롬프트(사용자 말)의 예시는 답으로 읽지 않음" "약 10~20분|약 30분|약 25분|없음" \
  "$("$AW" peek eta-claude | grep -o '약 10~20분' | head -1)|$("$AW" peek eta-agy | grep -o '약 30분' | head -1)|$("$AW" peek eta-kiro | grep -o '약 25분' | head -1)|$(case "$("$AW" peek eta-user)" in (*"예상 소요   :"*) echo 있음 ;; (*) echo 없음 ;; esac)"
# 시작 시각을 3분 전으로 돌려 예상(1분)을 넘긴 것처럼
m="$AW_HOME/workers/eta-over/meta"
sed "s/^started=.*/started=$(( $(date +%s) - 180 ))/" "$m" > "$m.new" && mv "$m.new" "$m"
has "예상보다 오래 걸리면 알림" "$("$AW" peek eta-over)" "예상보다 2m"
fin eta-text
has "끝난 워커는 실제 걸린 시간과 견줌" "$("$AW" peek eta-text)" "(실제 "
stop_all eta-claude eta-agy eta-kiro eta-user eta-over
"$AW" clean >/dev/null 2>&1

head_ "21. 에이전트 고르기 (aw pick, 실험용)"
# 가짜 curl: 인자·표준 입력(설정)·본문을 남기고 정해 둔 응답을 돌려줍니다. 가짜 에이전트는 인자를 찍습니다.
# PATH 를 좁혀 이 컴퓨터에 깔린 진짜 에이전트가 후보에 끼지 않게 합니다.
PK="$TMPROOT/pick-t"; mkdir -p "$PK/bin" "$PK/stub" "$PK/nogit"
cat > "$PK/bin/curl" <<'STUB'
#!/bin/sh
d=$PICK_STUB
printf '%s\n' "$@" > "$d/args"
cat > "$d/config"
out=''
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    --data-binary) cp "${2#@}" "$d/body"; shift 2 ;;
    *) shift ;;
  esac
done
code=$(cat "$d/code" 2>/dev/null || echo 200)
if [ "$code" = 000 ]; then echo "curl: (7) Failed to connect to api.typesafe.ai" >&2; printf 000; exit 7; fi
cat "$d/resp" > "$out"
printf '%s' "$code"
STUB
for a in claude codex; do printf '#!/bin/sh\nprintf "%%s\\n" "$0" "$@"\n' > "$PK/bin/$a"; done
chmod +x "$PK/bin/"*
export PICK_STUB="$PK/stub"
PKPATH="$PK/bin:/usr/bin:/bin"
awp() { PATH="$PKPATH" "$AW" "$@"; }
resp() { # <고른 것> <확신>
  printf '{"model":"jev-1.13.0","answers":{"agent":{"type":"choice","choice":"%s","probabilities":{"claude":0.1,"codex":0.9},"confidence":%s}},"usage":{"input_tokens":300,"output_tokens":30}}\n' "$1" "$2" > "$PK/stub/resp"
}
resp codex 0.8

out=$(awp pick -- 리뷰해줘 2>&1); code=$?
has_all "꺼져 있으면 상태에 켜는 법, 띄우지 않고 코드 1" "$(awp pick)
$out
rc=$code" "aw pick on" "꺼져 있습니다" "rc=1"

out=$(awp pick on < /dev/null)
has_all "aw pick on 이 권장 설명(모델·수준 줄)을 만들고, 키가 없으면 넣는 법을 알림" "$(cat "$AW_PICK" 2>/dev/null)
$out" "  claude-opus-5-5@xhigh " "  gemini-helium-low " "  gemini-helium-high " "aw pick key"
out=$(awp pick --dry-run -- 리뷰해줘 2>&1); code=$?
awp pick --fallback none --dry-run -- 리뷰해줘 >/dev/null 2>&1; code2=$?
has_all "키가 없으면 첫 후보로 대신 (코드 0), --fallback none 이면 멈춤 (코드 1)" "$out
rc=$code none=$code2" "키가 없음" "고른 에이전트: claude   (Jev 를 못 써서 대신)" "rc=0 none=1"

KEY=tsk_test_0123456789abcdef
out=$(printf '%s\n' "$KEY" | awp pick key)
check "키 파일은 나만 읽기 (600)" 600 "$(stat -c %a "$AW_PICK_KEYFILE" 2>/dev/null || stat -f %Lp "$AW_PICK_KEYFILE")"
hasnt "키를 넣을 때 키 전체를 찍지 않음" "$out" "$KEY"
out=$(awp pick)
has_all "상태에 가린 키와 설치된 후보" "$out" "tsk_…cdef" "codex     있음"
hasnt "상태에 키 전체가 없음" "$out" "$KEY"

# git 저장소 안에서 돌려야 codex 에 --skip-git-repo-check 가 안 붙습니다 (테스트를 어디서 돌리든 같게)
out=$(cd "$REPO" && awp pick --dry-run -n rv -- 'src/auth 를 "검토"해줘 \ 끝
둘째 줄'); code=$?
has_all "dry-run: 코드 0, 고른 에이전트와 확신, 띄울 정석 명령, 워커는 안 띄움" "$out
rc=$code worker=$([ -d "$AW_HOME/workers/rv" ] && echo 있음 || echo 없음)" \
  "고른 에이전트: codex   확신 0.80" "aw run -n 'rv' -- codex exec --json 'src/auth" "rc=0 worker=없음"
hasnt "키가 curl 의 인자에 없음" "$(cat "$PK/stub/args")" "$KEY"
has_all "키는 표준 입력의 설정으로, 주소는 systemone" "$(cat "$PK/stub/config" "$PK/stub/args")" "Bearer $KEY" "https://api.typesafe.ai/v1/systemone"
body=$(cat "$PK/stub/body"); nodevin=''
PATH=/usr/bin:/bin command -v devin >/dev/null 2>&1 || nodevin='!"devin"'
if command -v python3 >/dev/null 2>&1; then
  python3 -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$PK/stub/body" 2>/dev/null && body="$body
json=ok"
else body="$body
json=ok"; fi
has_all "본문: 올바른 JSON 의 Choice 질문, 작업은 이스케이프, 설치된 후보만" "$body" '"type":"choice"' \
  'src/auth 를 \"검토\"해줘 \\ 끝\n둘째 줄' '"claude":"Claude Code' ${nodevin:+"$nodevin"} "json=ok"
if command -v python3 >/dev/null 2>&1; then
  long=$(python3 -c 'print("가나다 \"q\" \\ " * 3000)')
  awp pick --dry-run -- "$long" >/dev/null 2>&1
  n=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1], encoding="utf-8"))["state"]["task"].encode()))' "$PK/stub/body" 2>/dev/null)
  if [ -n "$n" ] && [ "$n" -le 12000 ]; then ok "긴 작업은 앞 12KB 만, 글자가 깨지지 않게 ($n 바이트)"; else ng "긴 작업 자르기 ($n)"; fi
else skip 1 "python3 가 없어 긴 작업의 JSON 길이를 잴 수 없음"
fi
out=$(awp pick --dry-run --no-say --no-brief -- 작업 2>&1); code=$?
has_all "pick 이 --no-say 를 받아 aw run 으로 넘김" "$out
rc=$code" "aw run --no-say --no-brief -- codex" "rc=0"
env TYPESAFE_API_KEY=envkey_987 PATH="$PKPATH" "$AW" pick --dry-run -- x >/dev/null 2>&1
c1=$(grep -o 'Bearer [^"]*' "$PK/stub/config")
env TYPESAFE_API_KEY=envkey_987 PATH="$PKPATH" "$AW" pick --key argkey_654 --dry-run -- x >/dev/null 2>&1
check "키 순서: TYPESAFE_API_KEY 가 파일보다, --key 가 환경변수보다 먼저. --key 는 저장하지 않음" \
  "Bearer envkey_987|Bearer argkey_654|$KEY" "$c1|$(grep -o 'Bearer [^"]*' "$PK/stub/config")|$(cat "$AW_PICK_KEYFILE")"
hasnt "--key 도 curl 의 인자에는 안 실림" "$(cat "$PK/stub/args")" "argkey_654"
out=$(awp pick --fallback none --key 'bad"key' --dry-run -- x 2>&1); code=$?
has_all "따옴표가 든 키는 Jev 에 안 보내고 알림 (none 이면 코드 1)" "$out
rc=$code" "쓸 수 없는 글자" "rc=1"
awp pick key tsk_arg_saved_1234567 >/dev/null
check "aw pick key <키> 로 저장" tsk_arg_saved_1234567 "$(cat "$AW_PICK_KEYFILE")"
printf '%s\n' "$KEY" | awp pick key >/dev/null

# Jev 를 못 쓰는 경우(5xx, 연결 실패)는 조금 쉬었다가 다시 해 보느라 몇 초씩 걸려서, 응답 코드마다 따로 둔
# 가짜 응답과 따로 둔 기록 폴더(임시 파일이 다른 시험과 섞이지 않게)로 지금 뒤에서 돌려 두고 아래에서 봅니다.
BG="$PK/bghome"; jev_pids=''
jev_bg() { # <폴더 이름> <응답 코드> <명령...>  → $PK/<폴더>/out, rc
  jb_d="$PK/$1"; mkdir -p "$jb_d"; echo "$2" > "$jb_d/code"; cp "$PK/stub/resp" "$jb_d/resp"; shift 2
  ( env PICK_STUB="$jb_d" AW_HOME="$BG" PATH="$PKPATH" "$@" > "$jb_d/out" 2>&1; echo $? > "$jb_d/rc" ) &
  jev_pids="$jev_pids $!"
}
jev_bg j503 503 env AW_PICK_FALLBACK=codex "$AW" pick --dry-run -- 뭔가
jev_bg j000a 000 "$AW" pick --fallback codex --dry-run -- 뭔가
jev_bg j000b 000 "$AW" pick --fallback devin --dry-run -- 뭔가
jev_bg j000c 000 "$AW" pick -n pk-jevdown -d "$PK/nogit" -- 뭔가

# 실제로 띄움: git 저장소 밖이면 codex 에 --skip-git-repo-check
out=$(awp pick -n pk-run -d "$PK/nogit" -- 로그인 버그 고쳐줘); code=$?
fin pk-run
has_all "띄우면 코드 0, 고른 에이전트의 정석 호출로 돎, meta·status 에 고른 것, 임시 파일은 치움" "rc=$code
$(awp result pk-run)
picked=$(sed -n 's/^picked=//p' "$AW_HOME/workers/pk-run/meta")
$(awp status pk-run)
tmp=$(ls -a "$AW_HOME" | grep -c '^\.pick\.')" \
  "rc=0" "$(printf '%s\n' "$PK/bin/codex" exec --json --skip-git-repo-check '로그인 버그 고쳐줘')" "picked=codex" "codex 를 고름 (확신 0.80)" "tmp=0"
hasnt "워커 기록에 키가 없음" "$(cat "$AW_HOME/workers/pk-run/"* 2>/dev/null)" "$KEY"

printf '큰 작업\n' > "$PK/task.md"
out=$(cd "$PK" && PATH="$PKPATH" "$AW" pick --dry-run -f task.md)
has "-f 면 에이전트에도 파일로 (codex 는 -)" "$out" "-f '$PK/task.md' -- codex exec --json --skip-git-repo-check -"

resp codex 0.3
out=$(awp pick -n pk-low -- 뭔가 2>&1); code=$?
awp pick --min-confidence 0 --dry-run -- 뭔가 >/dev/null 2>&1; c0=$?
awp pick --min-confidence 2 -- 뭔가 >/dev/null 2>&1; c2=$?
has_all "확신이 하한보다 낮으면 알리고 안 띄움 (코드 3). --min-confidence 0 이면 1등을 씀, 1 을 넘으면 코드 1" "$out
rc=$code worker=$([ -d "$AW_HOME/workers/pk-low" ] && echo 있음 || echo 없음) min0=$c0 min2=$c2" \
  "확신이 낮아" "rc=3 worker=없음 min0=0 min2=1"

resp gpt 0.9
out=$(awp pick --dry-run -- 뭔가 2>&1); code=$?
has_all "후보에 없는 답이면 첫 후보로 대신 (코드 0)" "$out
rc=$code" "답을 읽지 못함" "rc=0"
resp codex 0.8
echo 401 > "$PK/stub/code"
out=$(awp pick --fallback none --dry-run -- 뭔가 2>&1); code=$?
has_all "401 은 키를 확인하라고 (--fallback none 이면 코드 1)" "$out
rc=$code" "aw pick key" "rc=1"
# Jev 가 안 될 때 (예산, 서버, 네트워크): 대신 띄울 에이전트로
echo 402 > "$PK/stub/code"; echo '{"detail":"credit balance is too low"}' > "$PK/stub/resp"
out=$(awp pick --dry-run -- 뭔가 2>&1); code=$?
has_all "402(예산)면 이유를 알리고 설명 파일의 첫 후보로 대신 (코드 0)" "$out
rc=$code" "credit balance is too low" "claude -p --output-format stream-json --verbose '뭔가'" "rc=0"
# 위에서 뒤로 돌려 둔 것들
wait $jev_pids
has_all "5xx 면 AW_PICK_FALLBACK 의 에이전트로 (코드 0)" "$(cat "$PK/j503/out")
rc=$(cat "$PK/j503/rc")" "고른 에이전트: codex   (Jev 를 못 써서 대신)" "rc=0"
has_all "연결 실패면 이유를 알리고 --fallback 으로 (코드 0), 대신 띄울 에이전트가 없으면 코드 1" "$(cat "$PK/j000a/out")
rc=$(cat "$PK/j000a/rc") nodevin=$(cat "$PK/j000b/rc")" "닿지 못함" "rc=0 nodevin=1"
fin_in "$BG" pk-jevdown
has_each "Jev 가 안 돼도 실제로 띄우고 meta·status 에 Jev 오류" "rc=$(cat "$PK/j000c/rc")" "rc=0" \
  "$(cat "$BG/workers/pk-jevdown/meta")" "pick_jev_error=닿지 못함" "$(env AW_HOME="$BG" PATH="$PKPATH" "$AW" status pk-jevdown)" "Jev 를 못 써서 대신 띄움"
rm -f "$PK/stub/code"; resp codex 0.8

# 모델과 추론 수준: 들여 쓴 줄이 그 에이전트의 모델. 한 요청에 에이전트와 모델 질문을 같이 보냄
cp "$AW_PICK" "$PK/pick.agents-only"
cat > "$AW_PICK" <<'P'
# 시험용
claude Claude Code.
  claude-sonnet-5@medium Simple work.
  claude-opus-5-5@xhigh Ordinary work.
codex Codex CLI.
  gpt-5.6-luna@medium Simple work.
  gpt-5.6-sol@xhigh Hard work.
P
printf '%s\n' '{"model":"jev-1.13.0","answers":{"agent":{"type":"choice","choice":"codex","probabilities":{"claude":0.1,"codex":0.9},"confidence":0.8},"model_claude":{"type":"choice","choice":"claude-opus-5-5@xhigh","probabilities":{"claude-sonnet-5@medium":0.2,"claude-opus-5-5@xhigh":0.8},"confidence":0.6},"model_codex":{"type":"choice","probabilities":{"gpt-5.6-luna@medium":0.05,"gpt-5.6-sol@xhigh":0.95},"choice":"gpt-5.6-sol@xhigh","confidence":0.9}},"usage":{"input_tokens":400,"output_tokens":60}}' > "$PK/stub/resp"
out=$(awp pick --dry-run -d "$PK/nogit" -- '보안 검토'); code=$?
has_all "모델까지 고르면 (코드 0) 고른 모델과 확신, codex 는 --model 과 -c model_reasoning_effort" "$out
rc=$code" "고른 모델    : gpt-5.6-sol@xhigh   확신 0.90" \
  "codex exec --json --skip-git-repo-check --model 'gpt-5.6-sol' -c 'model_reasoning_effort=xhigh' '보안 검토'" "rc=0"
body=$(cat "$PK/stub/body")
mixed=$(printf '%s' "$body" | sed 's/"model_claude".*//' | grep -c 'claude-sonnet-5@medium')
json=ok; if command -v python3 >/dev/null 2>&1; then
  python3 -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$PK/stub/body" 2>/dev/null || json=bad
fi
has_all "본문(올바른 JSON): 에이전트 질문, 후보마다 모델 질문(모델@수준), 에이전트 선택지엔 모델 줄이 안 섞임" "$body
json=$json mixed=$mixed" '"agent":{"type":"choice"' '"model_claude":{"type":"choice"' '"gpt-5.6-sol@xhigh":"Hard work."' "json=ok mixed=0"
out=$(awp pick -n pk-model -d "$PK/nogit" -- '보안 검토'); code=$?
fin pk-model
has_each "모델 옵션이 실제 명령에, meta·status 에 고른 모델" "$(awp result pk-model)" "model_reasoning_effort=xhigh" \
  "pick_model=$(sed -n 's/^pick_model=//p' "$AW_HOME/workers/pk-model/meta")" "pick_model=gpt-5.6-sol@xhigh" "$(awp status pk-model)" "모델 gpt-5.6-sol@xhigh (확신 0.90)"
# 모델 확신이 낮으면 에이전트는 띄우되 모델은 기본값
sed 's/"choice":"gpt-5.6-sol@xhigh","confidence":0.9/"choice":"gpt-5.6-sol@xhigh","confidence":0.2/' "$PK/stub/resp" > "$PK/stub/r.low" && cp "$PK/stub/r.low" "$PK/stub/resp"
out=$(awp pick --dry-run -d "$PK/nogit" -- '보안 검토'); code=$?
has_all "모델 확신이 낮으면 기본값 (--model 을 안 붙임, 코드 0)" "$out
rc=$code" "고른 모델    : 기본값   (확신 0.20" "!--model" "rc=0"
# 에이전트별로 수준을 넘기는 법. 모델 줄이 하나면 묻지 않고 씀. devin 은 모델 옵션을 프롬프트 뒤에
bad=''
for c in "claude:claude-opus-5-5@xhigh:--model 'claude-opus-5-5' --effort 'xhigh'" \
         "agy:gemini-3.8-flash@low:--model 'gemini-3.8-flash' --effort 'low'" \
         "devin:swe-2@max:--model 'swe-2-max'" \
         "kiro-cli:claude-sonnet-5:--model 'claude-sonnet-5' --agent-engine v3" \
         "codex:gpt-5.6-luna:--model 'gpt-5.6-luna'" \
         "devin:swe-2-max:devin -p '작업' --model 'swe-2-max'"; do
  ag=${c%%:*}; rest=${c#*:}; spec=${rest%%:*}; want=${rest#*:}
  printf '%s Agent.\n  %s Only model.\n' "$ag" "$spec" > "$AW_PICK"
  [ -x "$PK/bin/$ag" ] || { printf '#!/bin/sh\n' > "$PK/bin/$ag"; chmod +x "$PK/bin/$ag"; }
  out=$(awp pick --dry-run -- 작업 2>&1)
  case "$out" in *"$want"*"모델 줄이 하나라 묻지 않았습니다"* | *"모델 줄이 하나라 묻지 않았습니다"*"$want"*) ;; *) bad="$bad [$ag $spec]" ;; esac
done
check "에이전트마다 모델·수준 옵션 (모델 줄이 하나면 묻지 않음, devin 은 프롬프트 뒤에)" "" "$bad"
rm -f "$PK/bin/agy" "$PK/bin/devin" "$PK/bin/kiro-cli"

# 모델이 거부되면(없는 모델 등) 워커가 모델 옵션 없이 한 번 더 돎. 지시문과 기본 옵션은 두 번째에도 붙음
cp "$PK/bin/codex" "$PK/codex.orig"
cat > "$PK/bin/codex" <<'F'
#!/bin/sh
case " $* " in *" bogus-1 "*) echo "Error: Unknown model: 'bogus-1'" >&2; exit 1 ;; esac
printf '%s\n' "$0" "$@"
F
chmod +x "$PK/bin/codex"
printf 'codex Codex.\n  bogus-1@high Only.\n' > "$AW_PICK"
printf 'codex --sandbox workspace-write\ncodex --model good-default\n' > "$PK/defaults"
printf '지시문 한 줄.\n' > "$PK/brief"
env AW_DEFAULTS="$PK/defaults" AW_BRIEF="$PK/brief" PATH="$PKPATH" "$AW" pick -n pk-fb -d "$PK/nogit" -- '작업 해줘' >/dev/null 2>&1
fin pk-fb
# cmd.orig 도 되돌아간 명령이어야 aw resume 이 없는 모델을 다시 안 씀
out=$(awp result pk-fb)
has_each "모델이 거부되면 고른 모델을 빼고 다시 돌아 성공 (기본 옵션의 모델·권한과 지시문은 붙음, cmd.orig 도 그 명령)" \
  "exit=$(cat "$AW_HOME/workers/pk-fb/exit")" "exit=0" "$out" "!bogus-1" "$out" "good-default" "$out" "workspace-write" "$out" "지시문 한 줄." \
  "$(cat "$AW_HOME/workers/pk-fb/cmd.orig")" "!bogus-1"
has_each "되돌아간 기록: 첫 시도의 오류, meta, aw status" "$(cat "$AW_HOME/workers/pk-fb/err.model" 2>/dev/null)" "Unknown model" \
  "pick_fallback=$(sed -n 's/^pick_fallback=//p' "$AW_HOME/workers/pk-fb/meta")" "pick_fallback=1" "$(awp status pk-fb)" "모델이 거부돼"
# 모델과 상관없는 실패는 다시 돌리지 않음. 모델을 안 골랐으면 되돌아갈 스크립트도 없음
cat > "$PK/bin/codex" <<'F'
#!/bin/sh
echo "network down" >&2; exit 2
F
env AW_DEFAULTS="$PK/defaults" PATH="$PKPATH" "$AW" pick -n pk-nofb -d "$PK/nogit" -- '작업' >/dev/null 2>&1
fin pk-nofb
check "모델과 상관없는 실패는 그대로 (코드 2, 다시 안 돎), 모델을 안 골랐으면 fallback.sh 없음" "2 다시안돎 없음" \
  "$(cat "$AW_HOME/workers/pk-nofb/exit") $([ -f "$AW_HOME/workers/pk-nofb/out.model" ] && echo 다시돎 || echo 다시안돎) $([ -f "$AW_HOME/workers/pk-run/fallback.sh" ] && echo 있음 || echo 없음)"
mv "$PK/codex.orig" "$PK/bin/codex"
cp "$PK/pick.agents-only" "$AW_PICK"
resp codex 0.8

# 빼기: --without 과 AW_PICK_WITHOUT. 에이전트, 에이전트:모델(수준 상관없이), 에이전트:모델@수준
printf 'claude Claude.\n  claude-sonnet-5@low S.\n  claude-opus-5-5@xhigh O.\ncodex Codex.\n  gpt-6-luna@medium L.\n  gpt-6-astra@xhigh A.\n' > "$PK/pick.w"
printf '%s\n' '{"model":"jev-1.13.0","answers":{"agent":{"type":"choice","choice":"claude","probabilities":{"claude":0.9,"codex":0.1},"confidence":0.8}},"usage":{"input_tokens":1,"output_tokens":1}}' > "$PK/stub/resp"
awpw() { env AW_PICK="$PK/pick.w" PATH="$PKPATH" "$AW" "$@"; }
awpw pick --without codex:gpt-6-astra --dry-run -- 작업 >/dev/null 2>&1
has_all "에이전트:모델 이면 그 모델 줄을 Jev 에 안 보내고 다른 에이전트의 모델 줄은 그대로" "$(cat "$PK/stub/body")" '!"gpt-6-astra@xhigh"' '"claude-sonnet-5@low"'
printf '%s\n' '{"model":"jev-1.13.0","answers":{"agent":{"type":"choice","choice":"codex","probabilities":{"claude":0.1,"codex":0.9},"confidence":0.8}},"usage":{"input_tokens":1,"output_tokens":1}}' > "$PK/stub/resp"
has "남은 한 줄은 묻지 않고 씀" "$(awpw pick --without codex:gpt-6-astra --dry-run -- 작업 2>&1)" "고른 모델    : gpt-6-luna@medium   (모델 줄이 하나라"
printf '%s\n' '{"model":"jev-1.13.0","answers":{"agent":{"type":"choice","choice":"claude","probabilities":{"claude":0.9,"codex":0.1},"confidence":0.8}},"usage":{"input_tokens":1,"output_tokens":1}}' > "$PK/stub/resp"
awpw pick --without claude:claude-opus-5-5@xhigh --dry-run -- 작업 >/dev/null 2>&1
hasnt "에이전트:모델@수준 이면 그 줄 하나를 뺌" "$(cat "$PK/stub/body")" '"claude-opus-5-5@xhigh"'
rm -f "$PK/stub/args"
out=$(awpw pick --without codex --dry-run -- 작업 2>&1)
has_each "에이전트를 빼면 (--without, AW_PICK_WITHOUT) 남은 후보만 쓰고 뺀 것을 알림, 상태에도 뺀 것" \
  "$out" "고른 에이전트: claude   (후보가 이것 하나라 묻지 않았습니다)" "$out" "(뺀 것: codex" \
  "$(env AW_PICK_WITHOUT=codex AW_PICK="$PK/pick.w" PATH="$PKPATH" "$AW" pick --dry-run -- 작업 2>&1)" "고른 에이전트: claude   (후보가 이것 하나라" \
  "$(env AW_PICK_WITHOUT=codex:gpt-6-luna AW_PICK="$PK/pick.w" PATH="$PKPATH" "$AW" pick)" "(뺌) L."
out=$(awpw pick --without claude,codex --dry-run -- 작업 2>&1); code=$?
has_all "다 빼면 알리고 코드 1" "$out
rc=$code" "뺀 것: claude codex" "rc=1"
out=$(awpw pick --without codx --without codex:nope --dry-run -- 작업 2>&1)
has_all "모르는 에이전트나 없는 모델 줄을 빼려 하면 알림" "$out" "모르는 에이전트라 뺄 수 없습니다: codx" "그 모델 줄이 없습니다: codex:nope"
# Jev 에 닿지 못할 때 (연결 실패는 한 번만 다시 해 봐서 5xx 보다 빠름)
echo 000 > "$PK/stub/code"
out=$(awpw pick --without claude --dry-run -- 작업 2>&1)
has "Jev 를 못 쓸 때 대신 띄우는 것도 뺀 것을 건너뜀" "$out" "고른 에이전트: codex   (Jev 를 못 써서 대신)"
rm -f "$PK/stub/code"
awpw pick -n pk-without --without codex:gpt-6-astra -d "$PK/nogit" -- 작업 >/dev/null 2>&1
check "meta 에 뺀 것" "codex:gpt-6-astra" "$(sed -n 's/^pick_without=//p' "$AW_HOME/workers/pk-without/meta")"
fin pk-without
resp codex 0.8

# 후보가 하나면 묻지 않음
rm -f "$PK/stub/args"
grep -v '^[[:space:]]' "$AW_PICK" | sed 's/^codex /#codex /' > "$AW_PICK.new" && mv "$AW_PICK.new" "$AW_PICK"
out=$(awp pick --dry-run -- 뭔가 2>&1)
has_all "후보가 하나면 Jev 에 묻지 않고 그걸 씀" "$out
asked=$([ -f "$PK/stub/args" ] && echo 물음 || echo 안물음)" "claude -p --output-format stream-json --verbose '뭔가'" "asked=안물음"

# 끄고 켜기: 고친 설명과 키는 남음
awp pick off >/dev/null
moved=$([ -f "$AW_PICK.off" ] && [ ! -f "$AW_PICK" ] && echo 옮김 || echo 이상함)
awp pick -- 뭔가 >/dev/null 2>&1; code=$?
key=$([ -f "$AW_PICK_KEYFILE" ] && echo 남음 || echo 지움)
awp pick on < /dev/null >/dev/null
back=$(grep -qF '#codex ' "$AW_PICK" && echo 돌아옴 || echo 안돌아옴)
awp pick on --force < /dev/null >/dev/null
check "aw pick off 는 설명을 .off 로 옮기고 (끄면 코드 1, 키는 남음), 다시 켜면 고친 설명이 돌아오고, --force 면 권장값으로" \
  "옮김 1 남음 돌아옴 권장값" "$moved $code $key $back $(grep -qF '#codex ' "$AW_PICK" && echo 고친설명 || echo 권장값)"
rm -f "$AW_PICK" "$AW_PICK_KEYFILE"
out=$(awp pick on --key tsk_on_key_7654321 < /dev/null)
check "aw pick on --key 가 켜고 키를 저장" "켬 tsk_on_key_7654321" "$([ -f "$AW_PICK" ] && echo 켬 || echo 안켬) $(cat "$AW_PICK_KEYFILE" 2>/dev/null)"
hasnt "aw pick on --key 가 키 전체를 찍지 않음" "$out" tsk_on_key_7654321
awp clean >/dev/null 2>&1

head_ "22. 모델 목록 (aw models)"
# 가짜 CLI 가 실제 형식 그대로 목록을 내고, 에이전트로 불리면 인자를 찍습니다. 목록은 $MF 의 파일이라 바꿀 수 있습니다.
MF="$TMPROOT/models-t"; MB="$MF/bin"; mkdir -p "$MB" "$MF/codex"
export MF
for a in agy devin kiro-cli claude; do
  cat > "$MB/$a" <<'F'
#!/bin/sh
n=${0##*/}
case "$n:$*" in
  agy:models | "devin:models list" | "kiro-cli:chat --list-models")
    echo called >> "$MF/$n.calls"
    [ -f "$MF/$n.fail" ] && exit 1
    cat "$MF/$n.list"; exit 0 ;;
esac
printf '%s\n' "$0" "$@"
F
  chmod +x "$MB/$a"
done
printf 'gemini-helium-high\tGemini Helium (High)\ngemini-helium-low\tGemini Helium (Low)\ngemini-3.1-pro-high\tGemini 3.1 Pro (High)\n' > "$MF/agy.list"
cat > "$MF/devin.list" <<'L'
Available models (2 families)

SWE-2 (swe-2)
  aliases: swe
  swe-2-high                  SWE-2 High  [262K context, Free]
  swe-2-max                   SWE-2 Max  [262K context, Free]

Claude Opus 5.5 (claude-opus-5.5)
  claude-opus-5-5-high        Claude Opus 5.5 High  [1M context, $4 / 1M Input]

Pass a family slug, alias, or model UID to `--model` (e.g. `--model opus`)
or switch models in a session with `/model <name>`.
L
cat > "$MF/kiro-cli.list" <<'L'
Available models (* = default):

* auto                 1.00x credits      Models chosen by task for optimal usage
  claude-opus-5.5      2.00x credits      Experimental preview of Claude Opus 5.5
  claude-sonnet-5      1.30x credits      Claude Sonnet 5 model with 1M context window
L
cat > "$MF/codex/models_cache.json" <<'L'
{
  "fetched_at": "2026-09-29T00:00:00Z",
  "models": [
    {
      "slug": "gpt-6-astra",
      "visibility": "list"
    },
    {
      "slug": "gpt-6-luna",
      "visibility": "list"
    }
  ]
}
L
printf 'model = "gpt-6-astra"\nmodel_reasoning_effort = "medium"\n[features]\nmodel = "not-this"\n' > "$MF/codex/config.toml"
awm() { env PATH="$MB:/usr/bin:/bin" CODEX_HOME="$MF/codex" "$AW" "$@"; }

has_all "요약에 codex 모델 수와 기본 (config.toml 맨 위의 model), kiro-cli 의 기본(*), claude 는 목록 명령이 없음" "$(awm models)" \
  "codex     2     gpt-6-astra" "kiro-cli  3     auto" "목록 명령이 없어 확인하지 않음"
check "devin: 계열·별칭·ID 를 다 모음" "$(printf '%s\n' swe-2 swe swe-2-high swe-2-max claude-opus-5.5 claude-opus-5-5-high)" "$(awm models devin)"
check "agy: 모델 이름만" "$(printf '%s\n' gemini-helium-high gemini-helium-low gemini-3.1-pro-high)" "$(awm models agy)"
has "kiro-cli: 기본은 앞에 *" "$(awm models kiro-cli)" "* auto"
if awm models claude >/dev/null 2>&1; then ng "claude 목록을 안다고 함"; else ok "claude 목록은 모른다고 (코드 1)"; fi

# 기본 옵션의 모델이 목록에 있으면 붙이고, 없으면 그 줄을 빼고 CLI 기본으로
printf 'agy --model gemini-helium --effort high\ndevin --model swe\nkiro-cli --trust-all-tools\nkiro-cli --model gone-model\nclaude --model whatever-name\ncodex --model gpt-6-luna\n' > "$MF/defaults"
awd() { env PATH="$MB:/usr/bin:/bin" CODEX_HOME="$MF/codex" AW_DEFAULTS="$MF/defaults" "$AW" "$@"; }
has "agy 기본 모델이 목록에 있다고 표시함" "$(awd models)" "기본 옵션 --model gemini-helium: 목록에 있음"
awd run -n md-agy -- agy -p=작업 >/dev/null 2>&1
awd run -n md-devin -- devin -p 작업 >/dev/null 2>&1
out=$(awd run -n md-kiro -- kiro-cli chat 작업 2>&1)
awd run -n md-claude -- claude -p 작업 >/dev/null 2>&1
printf '#!/bin/sh\nprintf "%%s\\n" "$0" "$@"\n' > "$MB/codex"; chmod +x "$MB/codex"
awd run -n md-codex -- codex exec 작업 >/dev/null 2>&1
awm wait md-agy md-devin md-kiro md-claude md-codex --timeout 10 >/dev/null 2>&1
has "agy: 수준을 뗀 이름(gemini-helium)도 목록의 -high 와 맞음" "$(awm result md-agy)" "gemini-helium"
has "devin: 별칭(swe)도 목록에 있음" "$(awm result md-devin)" "swe"
has_all "kiro-cli: 목록에 없는 모델 줄은 빼고 다른 줄(권한)은 그대로" "$(awm result md-kiro)" "!gone-model" "--trust-all-tools"
has "kiro-cli: 뺀 줄 전체를 알림" "$out" "기본 옵션 '--model gone-model' 는 뺐습니다: 모델이 kiro-cli 의 모델 목록에 없음"
check "meta 에 뺀 줄" "--model gone-model" "$(sed -n 's/^default_model_dropped=//p' "$AW_HOME/workers/md-kiro/meta")"
has "claude: 목록을 모르면 그대로" "$(awm result md-claude)" "whatever-name"
has "codex: models_cache.json 의 모델이면 그대로" "$(awm result md-codex)" "gpt-6-luna"
# codex 의 목록은 그 파일을 받은 codex 의 버전(client_version)에 맞춘 것입니다. 옛 codex(계속 떠 있는 app-server 등)가
# 받아 쓴 목록이면 새 판에서 되는 모델이 빠져 있어서 믿지 않고, 정한 기본을 그대로 붙입니다 (실측: 0.172.0 을 깔았는데
# 0.159.0 의 목록이라 gpt-6.2-sol 이 없었음, 다른 세션의 알림).
MC="$MF/codex-stale"; MCB="$MF/bin-stale"; mkdir -p "$MC" "$MCB"
printf '#!/bin/sh\n[ "$1" = --version ] && { echo "codex-cli 0.172.0"; exit 0; }\nprintf "%%s\\n" "$0" "$@"\n' > "$MCB/codex"; chmod +x "$MCB/codex"
printf '{"fetched_at":"2026-11-25T03:04:01Z","etag":"W/\\"x\\"","client_version":"0.159.0","models":[{"slug":"gpt-6.1-sol","visibility":"list"}]}\n' > "$MC/models_cache.json"
printf 'codex --model gpt-6.2-sol\n' > "$MF/defaults-stale"
aws_() { env PATH="$MCB:$MB:/usr/bin:/bin" CODEX_HOME="$MC" AW_DEFAULTS="$MF/defaults-stale" "$AW" "$@"; }
aws_ run -n md-stale -- codex exec 작업 >/dev/null 2>&1; aws_ wait md-stale --timeout 10 >/dev/null 2>&1
has "낡은 codex 목록(다른 판이 받은 것)이면 정한 기본을 빼지 않음" "$(aws_ result md-stale)" "gpt-6.2-sol"
out=$(aws_ models 2>&1)
has "aw models 가 낡은 목록이라고 알림" "$out" "설치된 codex(0.172.0)와 다른 판(0.159.0)이 받아서 믿지 않음"
out=$(aws_ models codex 2>&1); rc=$?
has_all "aw models codex: 낡은 목록이면 이유와 함께 모른다고 (코드 1)" "$out
rc=$rc" "codex 를 한 번 돌리면 새로 받고" "rc=1"
# 같은 판이 받은 목록이면 전처럼 믿고, 목록에 없는 모델 줄은 뺍니다.
printf '{"client_version":"0.172.0","models":[{"slug":"gpt-6.1-sol","visibility":"list"}]}\n' > "$MC/models_cache.json"
aws_ run -n md-fresh -- codex exec 작업 >/dev/null 2>&1; aws_ wait md-fresh --timeout 10 >/dev/null 2>&1
hasnt "같은 판의 목록에 없는 모델 줄은 전처럼 뺌" "$(aws_ result md-fresh)" "gpt-6.2-sol"

# 캐시에 없는 모델은 한 번 새로 물어본 뒤 정함 (목록이 바뀌었을 수 있음)
printf 'kiro-cli --model claude-new-6\n' > "$MF/defaults"
: > "$MF/kiro-cli.calls"
printf '  claude-new-6         1.00x credits      new\n' >> "$MF/kiro-cli.list"
awd run -n md-kiro2 -- kiro-cli chat 작업 >/dev/null 2>&1
awm wait md-kiro2 --timeout 10 >/dev/null 2>&1
has "캐시에 없던 새 모델은 새로 물어 붙임" "$(awm result md-kiro2)" "claude-new-6"
check "그때 목록을 한 번 물어봄" 1 "$(grep -c called "$MF/kiro-cli.calls")"
: > "$MF/kiro-cli.calls"
awd run -n md-kiro3 -- kiro-cli chat 작업 >/dev/null 2>&1
check "캐시에 있으면 다시 묻지 않음" 0 "$(grep -c called "$MF/kiro-cli.calls")"
# 목록을 새로 받지 못하면(조회 실패) 낡은 캐시로 빼지 않고 그대로
printf 'kiro-cli --model not-in-cache\n' > "$MF/defaults"; touch "$MF/kiro-cli.fail"
awd run -n md-kiro4 -- kiro-cli chat 작업 >/dev/null 2>&1
awm wait md-kiro3 md-kiro4 --timeout 10 >/dev/null 2>&1
has "조회에 실패하면 정한 기본을 그대로" "$(awm result md-kiro4)" "not-in-cache"
rm -f "$MF/kiro-cli.fail"
awm models --refresh kiro-cli >/dev/null 2>&1
has "--refresh 로 다시 받음" "$(awm models kiro-cli)" "claude-new-6"

# aw pick: 목록에 없는 모델 줄은 고르지 않음
printf 'codex Codex.\n  gpt-6-luna@medium Simple.\n  gpt-5.6-terra@high Gone.\n' > "$MF/pick"
out=$(env PATH="$MB:$PK/bin:/usr/bin:/bin" CODEX_HOME="$MF/codex" AW_PICK="$MF/pick" PICK_STUB="$PK/stub" "$AW" pick --dry-run -- 리뷰 2>&1)
has_all "pick: 목록에 없는 줄은 뺐다고 알리고 남은 한 줄은 묻지 않고 씀" "$out" "고르지 않은 줄: gpt-5.6-terra@high" \
  "고른 모델    : gpt-6-luna@medium   (모델 줄이 하나라 묻지 않았습니다)"
has "pick 상태: 목록에 없는 줄 표시" "$(env PATH="$MB:$PK/bin:/usr/bin:/bin" CODEX_HOME="$MF/codex" AW_PICK="$MF/pick" "$AW" pick)" "(목록에 없음)"
awm clean >/dev/null 2>&1

head_ "23. 게이트웨이 (aw gateway)"
# 네트워크에 나가지 않습니다. curl 은 정해 둔 모델 목록을 돌려주고, codex·claude 는 받은 인자를 찍습니다.
GW="$TMPROOT/gw"; mkdir -p "$GW/bin" "$GW/stub" "$GW/codex" "$GW/cp"
cat > "$GW/bin/curl" <<'STUB'
#!/bin/sh
d=$GW_STUB
printf '%s\n' "$@" > "$d/args"
cat > "$d/config"
out=''
while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift 2 ;; *) shift ;; esac; done
cat "$d/resp" > "$out"
cat "$d/code" 2>/dev/null || printf 200
STUB
cat > "$GW/bin/codex" <<'STUB'
#!/bin/sh
printf '{"type":"thread.started","thread_id":"tid-gw"}\n'
printf '%s\n' "$@"
printf 'KEY=%s\n' "${OPENGATEWAY_API_KEY:-}"
STUB
cat > "$GW/bin/claude" <<'STUB'
#!/bin/sh
printf '%s\n' "$@"
printf 'KEY=%s\n' "${OPENGATEWAY_API_KEY:-}"
STUB
chmod +x "$GW/bin/"*
# providers 안의 {"id": 도 있는 실제 모양 그대로 (OpenGateway /v1/models)
pv='"providers":[{"id":"p1","region":"global"}]'
printf '{"object":"list","data":[%s,%s,%s,%s,%s]}\n' \
  "{\"id\":\"x/both\",\"object\":\"model\",\"status\":\"active\",\"endpoints\":[\"chat_completions\",\"messages\",\"responses\"],$pv}" \
  "{\"id\":\"x/resp\",\"object\":\"model\",\"status\":\"active\",\"endpoints\":[\"chat_completions\",\"responses\"],$pv}" \
  "{\"id\":\"x/msg\",\"object\":\"model\",\"status\":\"active\",\"endpoints\":[\"chat_completions\",\"messages\"],$pv}" \
  "{\"id\":\"x/chat\",\"object\":\"model\",\"status\":\"active\",\"endpoints\":[\"chat_completions\"],$pv}" \
  "{\"id\":\"x/old\",\"object\":\"model\",\"status\":\"deprecated\",\"endpoints\":[\"messages\",\"responses\"],$pv}" > "$GW/stub/resp"
printf 'codex --sandbox workspace-write\ncodex --model gpt-x\nclaude --permission-mode bypassPermissions\nclaude --model opus-x\nclaude --effort xhigh\n' > "$GW/defaults"
awg() { env -u OPENGATEWAY_API_KEY PATH="$GW/bin:/usr/bin:/bin" GW_STUB="$GW/stub" CODEX_HOME="$GW/codex" CLAUDE_PROFILE_ROOT="$GW/cp" AW_GATEWAY_KEYS="$GW/keys" AW_DEFAULTS="$GW/defaults" "$AW" "$@"; }

has "만든 게이트웨이가 없으면 그렇게 알림" "$(awg gateway)" "만든 게이트웨이가 없습니다"
out=$(awg gateway add opengateway --model x/both 2>&1)
has "add: 알려진 게이트웨이의 주소로 모델 목록을 봄" "$(cat "$GW/stub/args")" "https://apis.opengateway.ai/v1/models"
has_all "add: codex·claude 프로필을 만들고, 키가 없으면 넣는 법을 알려 줌" "$out" "codex : 만듦" "claude: 만듦" "키: 아직 없습니다. 넣기: aw gateway key opengateway"
cf="$GW/codex/opengateway.config.toml"; cd_="$GW/cp/opengateway"
check "codex 파일 첫 줄은 aw 표식" "# aw gateway: opengateway" "$(head -1 "$cf" | cut -c1-25)"
has_all "codex 파일에 게이트웨이 정의 (/v1), 모델, 앱 도구 끄기" "$(cat "$cf")" 'base_url = "https://apis.opengateway.ai/v1"' 'model = "x/both"' "apps = false"
has_all "claude 프로필에 주소 (/v1 없이), 키는 환경변수에서, 없으면 키 파일에서 읽음" "$(cat "$cd_/settings.json")" \
  '"ANTHROPIC_BASE_URL": "https://apis.opengateway.ai"' "printf %s \\\"\${OPENGATEWAY_API_KEY:-\$(cat '$GW/keys/opengateway' 2>/dev/null)}"
if [ -f "$cd_/.aw-gateway" ]; then ok "claude 프로필에 aw 표식"; else ng "claude 프로필에 표식이 없음"; fi
out=$(env OPENGATEWAY_API_KEY=sekrit PATH="$GW/bin:/usr/bin:/bin" GW_STUB="$GW/stub" CODEX_HOME="$GW/codex" CLAUDE_PROFILE_ROOT="$GW/cp" "$AW" gateway add opengateway --model x/both 2>&1)
hasnt "키는 curl 의 인자에 없음" "$(cat "$GW/stub/args")" "sekrit"
hasnt "키 값은 만든 파일에 없음" "$(cat "$cf" "$cd_/settings.json" "$cd_/.aw-gateway")" "sekrit"
has "키는 표준 입력의 설정으로" "$(cat "$GW/stub/config")" "Bearer sekrit"
has "다시 add 하면 바꿈" "$out" "codex : 바꿈"
has "상태: 셸의 환경변수" "$(env OPENGATEWAY_API_KEY=k PATH="$GW/bin:/usr/bin:/bin" CODEX_HOME="$GW/codex" CLAUDE_PROFILE_ROOT="$GW/cp" AW_GATEWAY_KEYS="$GW/keys" "$AW" gateway)" "키: 환경변수 \$OPENGATEWAY_API_KEY"
has "상태: 키가 없음" "$(awg gateway)" "키: 없음 — 넣기: aw gateway key opengateway"

# 키 넣기/빼기: 파일은 나만 읽기, 워커에는 환경변수로 넘기고 기록에는 안 남김
printf 'k-123456789abcdef\n' | awg gateway key opengateway >/dev/null 2>&1
check "key: 표준 입력의 키를 넣음" "k-123456789abcdef" "$(cat "$GW/keys/opengateway" 2>/dev/null)"
check "key: 나만 읽기 (600)" 600 "$(stat -c %a "$GW/keys/opengateway" 2>/dev/null || stat -f %Lp "$GW/keys/opengateway")"
has "상태: 넣어 둔 키 (가려서)" "$(awg gateway)" "넣어 둠 (k-12…cdef"
hasnt "상태에 키 전체는 안 보임" "$(awg gateway)" "k-123456789abcdef"
awg gateway models opengateway >/dev/null 2>&1
has "모델 목록도 넣어 둔 키로" "$(cat "$GW/stub/config")" "Bearer k-123456789abcdef"
if awg gateway key nosuchgw k >/dev/null 2>&1; then ng "모르는 게이트웨이에 키를 넣음"; else ok "key: 모르는 게이트웨이는 거절"; fi
awg gateway key opengateway 'k-arg-0123456789' >/dev/null 2>&1
check "key: 인자로 줘도 됨" "k-arg-0123456789" "$(cat "$GW/keys/opengateway" 2>/dev/null)"
printf 'k-123456789abcdef\n' | awg gateway key opengateway >/dev/null 2>&1

has_all "models codex: Responses 를 지원하는 모델만 (Messages 만 되는 모델은 뺌)" "$(awg gateway models opengateway codex)" "x/resp" "!x/msg"
has_all "models claude: Messages 를 지원하는 모델만 (chat 전용은 뺌)" "$(awg gateway models opengateway claude)" "x/msg" "!x/chat"
hasnt "providers 의 id 는 모델로 치지 않음" "$(awg gateway models opengateway)" "p1"

# 모델이 Responses 만 되면 claude 쪽은 만들지 않고, 전에 만든 claude 프로필은 지움
out=$(awg gateway add opengateway --model x/resp 2>&1)
has "Responses 만 되는 모델: claude 는 만들지 않음" "$out" "claude: 만들지 않음"
if [ -e "$cd_" ]; then ng "옛 모델의 claude 프로필이 남음"; else ok "옛 모델의 claude 프로필은 지움"; fi
has "codex 는 새 모델로" "$(cat "$cf")" 'model = "x/resp"'
out=$(awg gateway add gw-msg --url https://gw.example/v1/ --key-env GWKEY --model x/msg 2>&1)
if [ -e "$GW/codex/gw-msg.config.toml" ]; then ng "Messages 만 되는 모델인데 codex 를 만듦"; else ok "Messages 만 되는 모델: codex 는 만들지 않음"; fi
has "주소 끝의 /v1/ 은 떼고 씀" "$(cat "$GW/cp/gw-msg/settings.json")" '"ANTHROPIC_BASE_URL": "https://gw.example"'
if awg gateway add gw-chat --url https://gw.example --key-env GWKEY --model x/chat >/dev/null 2>&1; then ng "chat 전용 모델을 받아들임"; else ok "codex·claude 둘 다 안 되는 모델은 거절"; fi
if awg gateway add gw-none --url https://gw.example --key-env GWKEY --model x/nope >/dev/null 2>&1; then ng "목록에 없는 모델을 받아들임"; else ok "목록에 없는 모델은 거절"; fi
if [ -e "$GW/codex/gw-chat.config.toml" ] || [ -e "$GW/codex/gw-none.config.toml" ] || [ -e "$GW/cp/gw-none" ]; then ng "거절했는데 파일을 만듦"; else ok "거절하면 아무것도 만들지 않음"; fi
has "deprecated 모델은 알리고 만듦" "$(awg gateway add gw-old --url https://gw.example --key-env GWKEY --model x/old 2>&1)" "deprecated 상태입니다"
if awg gateway add 'bad name' --url https://gw.example --key-env K --model x/both >/dev/null 2>&1; then ng "잘못된 이름을 받아들임"; else ok "잘못된 이름은 거절"; fi
if awg gateway add gw-inj --url https://gw.example --key-env 'K;touch /tmp/aw-gw-inj' --model x/both >/dev/null 2>&1; then ng "잘못된 환경변수 이름을 받아들임"; else ok "잘못된 환경변수 이름은 거절"; fi
printf 500 > "$GW/stub/code"
has "목록을 못 받으면 확인 못 했다고 알리고 만듦" "$(awg gateway add gw-off --url https://gw.example --key-env GWKEY --model whatever 2>&1)" "확인하지 못했습니다"
if [ -f "$GW/codex/gw-off.config.toml" ] && [ -f "$GW/cp/gw-off/settings.json" ]; then ok "그때는 codex·claude 둘 다 만듦"; else ng "목록 없이 만들지 못함"; fi
rm -f "$GW/stub/code"
# aw 가 만들지 않은 같은 이름의 파일은 건드리지 않음
printf 'model = "mine"\n' > "$GW/codex/mine.config.toml"
has "남의 codex 파일은 건너뜀" "$(awg gateway add mine --url https://gw.example --key-env GWKEY --model x/both 2>&1)" "건너뜀"
check "남의 codex 파일은 그대로" 'model = "mine"' "$(cat "$GW/codex/mine.config.toml")"
has "남의 파일은 rm 도 남김" "$(awg gateway rm mine)" "남김"
if [ -f "$GW/codex/mine.config.toml" ] && [ ! -e "$GW/cp/mine" ]; then ok "rm 은 aw 가 만든 것만 지움"; else ng "rm 이 남의 파일을 지웠거나 우리 것을 남김"; fi

# 띄우기: 프로필이 모델을 정하면 기본 옵션의 모델 줄은 빠지고 나머지는 붙음
awg gateway add opengateway --model x/both >/dev/null 2>&1
out=$(awg run -n gw-c -- codex exec --json --profile opengateway 작업 2>&1)
has "codex --profile: 기본 모델을 뺐다고 알림" "$out" "프로필 opengateway 에 모델이 정해져 있음"
awg wait gw-c >/dev/null 2>&1
has_all "codex --profile: 기본 모델은 안 붙고 다른 기본 옵션은 붙음, 넣어 둔 키가 넘어감" "$(awg result gw-c)" "!gpt-x" "workspace-write" "KEY=k-123456789abcdef"
if grep -rq 'k-123456789abcdef' "$AW_HOME/workers/gw-c/launch.sh" "$AW_HOME/workers/gw-c/run.sh" "$AW_HOME/workers/gw-c/meta" "$AW_HOME/workers/gw-c/cmd" "$AW_HOME/workers/gw-c/cmd.orig"; then
  ng "키가 워커 기록 파일에 남음"
else ok "키는 워커 기록 파일(launch.sh, run.sh, meta, cmd)에 안 남음"; fi
awg run -n gw-m -- codex exec --json -m mine-model 작업 >/dev/null 2>&1; awg wait gw-m >/dev/null 2>&1
# codex -m 은 --model 과 같은 옵션이라 기본 모델(gpt-x)이 안 붙습니다
has_all "게이트웨이가 아닌 워커에는 키를 안 넘김 (codex -m 이면 기본 모델도 안 붙음)" "$(awg result gw-m)" "KEY=" "!gpt-x"
hasnt "게이트웨이가 아닌 워커에는 키 값이 없음" "$(awg result gw-m)" "k-123456789abcdef"
env OPENGATEWAY_API_KEY=k-from-env PATH="$GW/bin:/usr/bin:/bin" CODEX_HOME="$GW/codex" CLAUDE_PROFILE_ROOT="$GW/cp" AW_GATEWAY_KEYS="$GW/keys" AW_DEFAULTS="$GW/defaults" "$AW" run -n gw-e -- codex exec --json --profile opengateway 작업 >/dev/null 2>&1
awg wait gw-e >/dev/null 2>&1
has "셸의 환경변수가 키 파일보다 먼저" "$(awg result gw-e)" "KEY=k-from-env"
awg run -n gw-p -- codex exec --json --profile nomodel 작업 >/dev/null 2>&1; awg wait gw-p >/dev/null 2>&1
has "모델을 정하지 않는 프로필이면 기본 모델이 붙음" "$(awg result gw-p)" "gpt-x"
awg run -n gw-l --profile opengateway -- claude -p 작업 >/dev/null 2>&1; awg wait gw-l >/dev/null 2>&1
has_all "claude --profile(게이트웨이): 기본 모델은 안 붙고 수준 줄은 붙음, 키도 넘어감" "$(awg result gw-l)" "!opus-x" "xhigh" "KEY=k-123456789abcdef"
mkdir -p "$GW/cp/work"
awg run -n gw-w --profile work -- claude -p 작업 >/dev/null 2>&1; awg wait gw-w >/dev/null 2>&1
has "모델을 정하지 않는 claude 프로필이면 기본 모델이 붙음" "$(awg result gw-w)" "opus-x"
# 이어하기: codex 의 --profile 은 exec 의 옵션이라 resume 앞에 둠 (뒤에 두면 codex 가 거절)
awg resume gw-c -n gw-c2 -- 다음 >/dev/null 2>&1; awg wait gw-c2 >/dev/null 2>&1
check "codex 이어하기는 --profile 과 기본 옵션을 resume 앞에 (모델 줄은 빠짐)" "exec --profile opengateway --sandbox workspace-write resume tid-gw" "$(awg result gw-c2 | sed -n '2,8p' | tr '\n' ' ' | sed 's/ $//')"
awg resume gw-c2 -n gw-c3 -- 또 >/dev/null 2>&1; awg wait gw-c3 >/dev/null 2>&1
check "이은 워커를 다시 이어도 같음" "exec --profile opengateway --sandbox workspace-write resume tid-gw" "$(awg result gw-c3 | sed -n '2,8p' | tr '\n' ' ' | sed 's/ $//')"
awg rm gw-c gw-c2 gw-c3 gw-m gw-p gw-l gw-w gw-e >/dev/null 2>&1

has "key --rm: 키를 뺌" "$(awg gateway key opengateway --rm)" "키를 뺐습니다"
if [ -e "$GW/keys/opengateway" ]; then ng "key --rm 뒤에 키 파일이 남음"; else ok "key --rm 이 키 파일을 지움"; fi
printf 'k-123456789abcdef\n' | awg gateway key opengateway >/dev/null 2>&1

has "rm: 지움" "$(awg gateway rm opengateway)" "지움:"
if [ -e "$cf" ] || [ -e "$cd_" ]; then ng "rm 뒤에 남음"; else ok "rm 이 codex 파일과 claude 프로필을 지움"; fi
if [ -e "$GW/keys/opengateway" ]; then ng "rm 뒤에 키가 남음"; else ok "rm 이 넣어 둔 키도 지움"; fi

# aw uninstall 도 게이트웨이 프로필을 지움
UH="$GW/uhome"; mkdir -p "$UH"
awg gateway add opengateway --model x/both >/dev/null 2>&1
printf 'k-123456789abcdef\n' | awg gateway key opengateway >/dev/null 2>&1
out=$(env -u AW_DEFAULTS -u AW_BRIEF -u AW_PICK -u AW_PICK_KEYFILE -u AW_CONFIG HOME="$UH" XDG_CONFIG_HOME="$UH/.config" \
        AW_HOME="$UH/awhome" AW_PREFIX="$UH/bin" PATH="$GW/bin:/usr/bin:/bin" CODEX_HOME="$GW/codex" CLAUDE_PROFILE_ROOT="$GW/cp" \
        AW_GATEWAY_KEYS="$GW/keys" sh "$AW" uninstall --yes 2>&1)
has_all "uninstall 이 게이트웨이 키와 프로필을 보여 줌" "$out" "$GW/keys/opengateway" "== 게이트웨이 프로필"
if [ -e "$GW/keys/opengateway" ]; then ng "uninstall 뒤에 게이트웨이 키가 남음"; else ok "uninstall 이 게이트웨이 키를 지움"; fi
if [ -e "$cf" ] || [ -e "$cd_" ]; then ng "uninstall 뒤에 게이트웨이 프로필이 남음"; else ok "uninstall 이 게이트웨이 프로필을 지움"; fi
if [ -f "$GW/codex/mine.config.toml" ]; then ok "uninstall 은 남의 codex 파일을 남김"; else ng "uninstall 이 남의 파일을 지움"; fi

head_ "24. claude 프로필 (--profile, AW_CLAUDE_PROFILE, claude-use)"
PF="$TMPROOT/pf"; mkdir -p "$PF/bin" "$PF/root/work" "$PF/root/acct"
printf '#!/bin/sh\nprintf "{\\"session_id\\":\\"S1\\"}\\n"\nprintf "CFG=%%s\\n" "${CLAUDE_CONFIG_DIR:-}"\n' > "$PF/bin/claude"; chmod +x "$PF/bin/claude"
awf() { env -u AW_CLAUDE_PROFILE -u CLAUDE_CONFIG_DIR PATH="$PF/bin:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" CLAUDE_PROFILE_ROOT="$PF/root" "$@"; }
cfg() { awf "$AW" wait "$1" >/dev/null 2>&1; awf "$AW" result "$1" | sed -n 's/^CFG=//p'; }
out=$(awf env AW_CLAUDE_PROFILE=work "$AW" run -n pf1 -- claude -p x 2>&1)
check "AW_CLAUDE_PROFILE: claude 워커가 그 프로필로, 어디서 온 프로필인지 알림, meta 에 프로필" "$PF/root/work|알림|work" \
  "$(cfg pf1)|$(case "$out" in (*"claude 계정: work — AW_CLAUDE_PROFILE 에서"*) echo 알림 ;; esac)|$(sed -n 's/^profile=//p' "$AW_HOME/workers/pf1/meta")"
awf env AW_CLAUDE_PROFILE=work "$AW" run -n pf2 --profile acct -- claude -p x >/dev/null 2>&1
check "--profile 이 AW_CLAUDE_PROFILE 보다 먼저" "$PF/root/acct" "$(cfg pf2)"
out=$(awf env CLAUDE_CONFIG_DIR="$PF/root/acct" "$AW" run -n pf3 -- claude -p x 2>&1)
check "claude-use 로 바꾼 셸: 그 계정으로, 프로필 이름을 기록" "$PF/root/acct|acct" "$(cfg pf3)|$(sed -n 's/^profile=//p' "$AW_HOME/workers/pf3/meta")"
awf env CLAUDE_CONFIG_DIR="$PF/root/acct" "$AW" run -n pf4 --profile default -- claude -p x >/dev/null 2>&1
check "--profile default 는 셸의 CLAUDE_CONFIG_DIR 을 지움" "" "$(cfg pf4)"
awf env AW_CLAUDE_PROFILE=work "$AW" run -n pf5 -- sh -c 'echo "CFG=${CLAUDE_CONFIG_DIR:-}"' >/dev/null 2>&1
check "AW_CLAUDE_PROFILE 은 claude 가 아닌 명령에 안 붙음" "" "$(cfg pf5)"
awf "$AW" run -n pf6 -- claude -p x >/dev/null 2>&1; awf "$AW" wait pf6 >/dev/null 2>&1
awf env AW_CLAUDE_PROFILE=work "$AW" resume pf6 -n pf6r -- y >/dev/null 2>&1
check "기본 계정으로 띄운 워커는 AW_CLAUDE_PROFILE 이 있어도 기본 계정으로 이음" "" "$(cfg pf6r)"
awf "$AW" resume pf1 -n pf1r -- y >/dev/null 2>&1
check "프로필로 띄운 워커는 그 프로필로 이음" "$PF/root/work" "$(cfg pf1r)"
out=$(awf env AW_CLAUDE_PROFILE=nosuch "$AW" run -n pf7 -- claude -p x 2>&1); rc=$?
has_all "프로필 폴더가 없으면 띄우지 않고 (코드 1) 만드는 법을 알림" "$out
rc=$rc" "aw profile add claude nosuch" "rc=1"
if awf "$AW" run -n pf8 --profile '../x' -- claude -p x >/dev/null 2>&1; then ng "잘못된 프로필 이름을 받아들임"; else ok "잘못된 프로필 이름은 거절"; fi
awf "$AW" rm pf1 pf2 pf3 pf4 pf5 pf6 pf6r pf1r pf7 >/dev/null 2>&1

head_ "25. 도는 중에 메시지 넣기 (aw say)"
# 가짜 claude: 표준 입력의 user 줄마다 받았다는 표시(isReplay)와 결과를 냄. 내용에 SLEEP 이 있으면 3초 쉼. EOF 면 끝남 (실측과 같은 모양).
SY="$TMPROOT/say"; mkdir -p "$SY/bin"
cat > "$SY/bin/claude" <<'FAKE'
#!/bin/sh
printf '%s\n' "$@" > "$SAY_ARGS"
while IFS= read -r line; do
  case "$line" in *'"type":"user"'*) ;; *) continue ;; esac
  printf '{"type":"user","message":{"role":"user","content":"x"},"isReplay":true}\n'
  case "$line" in *SLEEP*) sleep 3 ;; esac
  c=$(printf '%s' "$line" | sed 's/.*"content":"\(.*\)"}}$/\1/')
  printf '{"duration_api_ms":1,"type":"result","num_turns":1,"result":"got: %s","session_id":"SY1"}\n' "$c"
done
FAKE
chmod +x "$SY/bin/claude"
aws() { env PATH="$SY/bin:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$SY/no-brief" SAY_ARGS="$SY/args" "$AW" "$@"; }
SC='claude -p --output-format stream-json --verbose'
# 가짜 claude 가 첫 메시지를 받아 처리하기 시작했는지 (aw say 를 넣기 전에 봄)
replayed() { grep -q '"isReplay":true' "$AW_HOME/workers/$1/out" 2>/dev/null; }

# 붙이다 죽은 aw say 의 잠금이 남아도 감시가 치우고 입력을 닫음 (워커가 끝남). 잠금을 치운 뒤 닫기는
# 감시의 15초 조용함 뒤라 오래 걸려서, 맨 먼저 띄워 두고 27절 끝에 봅니다. 뒤에서 가짜 claude 를 바꾸므로
# 따로 둔 사본으로 띄웁니다.
mkdir -p "$SY/bin15"; cp "$SY/bin/claude" "$SY/bin15/claude"
env PATH="$SY/bin15:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$SY/no-brief" SAY_ARGS="$SY/args15" "$AW" run -n sy15 -- $SC 'SLEEP 먼저' >/dev/null 2>&1
mkdir "$AW_HOME/workers/sy15/inbox.lock"; touch -t 202001010000 "$AW_HOME/workers/sy15/inbox.lock"

t0=$(date +%s)
out=$(aws run -n sy1 -- $SC '첫 "프롬프트" \ 탭	끝' 2>&1)
fin sy1; aws wait sy1 --timeout 20 >/dev/null 2>&1; rc=$?
check "say 모드 워커도 일을 마치면 곧 끝남 (입력을 닫음)" "0 곧" "$rc $([ $(( $(date +%s) - t0 )) -lt 10 ] && echo 곧 || echo 늦게)"
has "띄울 때 aw say 를 알려 줌" "$out" "도는 중에 메시지 넣기: aw say sy1"
check "프롬프트(따옴표, 역슬래시, 탭)가 그대로 전달됨" 'got: 첫 "프롬프트" \ 탭	끝' "$(aws result sy1 --field result)"
check "인자에서 프롬프트는 빠지고 입력 옵션이 붙음" "-p --output-format stream-json --verbose --input-format stream-json --replay-user-messages" "$(tr '\n' ' ' < "$SY/args" | sed 's/ $//')"
has_each "명령 기록(meta)에는 프롬프트가 그대로, meta 에 say=1" "$(aws status sy1)" '첫 "프롬프트"' "say=$(sed -n 's/^say=//p' "$AW_HOME/workers/sy1/meta")" "say=1"

# sy2·sy3·sy4 는 첫 메시지에서 3초 쉬는 동안 넣어 봅니다. 셋을 먼저 띄워 그 3초를 같이 씁니다.
aws run -n sy2 -- $SC 'SLEEP 먼저' >/dev/null 2>&1
aws run -n sy3 -- $SC 'SLEEP 먼저' >/dev/null 2>&1
aws run -n sy4 -- $SC 'SLEEP 먼저' >/dev/null 2>&1
waitfor 25 replayed sy2; waitfor 25 replayed sy3; waitfor 25 replayed sy4
has_all "say: 넣었다고 알리고 넣은 수와 전달 수" "$(aws say sy2 -- '둘째 메시지' 2>&1)" "sy2: 넣었습니다" "넣은 메시지 1개, 그중 전달 0개"
has "peek: 도는 중에도 넣은 메시지를 보여 줌" "$(aws peek sy2)" "넣은 메시지 1개"

aws say sy3 --now -- 지금 >/dev/null 2>&1
aws say sy3 --interrupt -- 끊고 >/dev/null 2>&1
has_each "--now 는 priority now, --interrupt 는 끊기 요청 뒤에 메시지" "$(sed -n 2p "$AW_HOME/workers/sy3/inbox")" '"priority":"now"' \
  "$(sed -n 3p "$AW_HOME/workers/sy3/inbox")" '"subtype":"interrupt"' "$(sed -n 4p "$AW_HOME/workers/sy3/inbox")" '"content":"끊고"'

# 끝나는 중(입력을 닫은 뒤)에는 넣지 않음
: > "$AW_HOME/workers/sy4/inbox.closed"
aws say sy4 -- 늦음 >/dev/null 2>&1; rc=$?
check "입력을 닫은 뒤에는 거절하고 inbox 에 안 붙음" "거절 1" "$([ "$rc" -ne 0 ] && echo 거절 || echo 넣음) $(grep -c '"type":"user"' "$AW_HOME/workers/sy4/inbox")"
kill "$(cat "$AW_HOME/workers/sy4/tailpid")" 2>/dev/null

# -f 의 프롬프트도 첫 메시지로 (줄바꿈은 \n)
printf '사양 첫 줄\n둘째 줄\n' > "$SY/spec.md"
aws run -n sy5 -f "$SY/spec.md" -- $SC >/dev/null 2>&1
# 지시문(brief)은 첫 메시지 앞에
printf '먼저 계획을 적으세요.\n' > "$SY/brief"
env AW_BRIEF="$SY/brief" PATH="$SY/bin:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" SAY_ARGS="$SY/args" "$AW" run -n sy6 -- $SC 일 >/dev/null 2>&1

fin sy2 sy3 sy4 sy5 sy6; aws wait sy2 sy3 sy4 sy5 sy6 --timeout 30 >/dev/null 2>&1
check "넣은 메시지까지 처리하고 끝남 (마지막 결과)" "got: 둘째 메시지" "$(aws result sy2 --field result)"
has "status: 넣은 메시지와 전달 수" "$(aws status sy2)" "넣은 메시지 1개, 그중 전달 1개"
out=$(aws say sy2 -- 늦음 2>&1); rc=$?
has_all "끝난 워커에는 거절하고 aw resume 을 알려 줌" "$out
rc=$rc" "aw resume sy2" "!rc=0"
check "--now·--interrupt 뒤에도 끝남" 0 "$(cat "$AW_HOME/workers/sy3/exit")"
has "-f 의 프롬프트가 첫 메시지" "$(head -1 "$AW_HOME/workers/sy5/inbox")" '"content":"사양 첫 줄\n둘째 줄"'
has "지시문은 첫 메시지 앞에 붙음" "$(head -1 "$AW_HOME/workers/sy6/inbox")" '"content":"먼저 계획을 적으세요.\n\n일"'

# 끄기: --no-say, AW_NO_SAY, 사용자가 준 --input-format, 파일과 인자 프롬프트를 같이 준 경우
aws run -n sy7 --no-say -- $SC 그대로 >/dev/null 2>&1; aws wait sy7 --timeout 10 >/dev/null 2>&1
check "--no-say 면 예전처럼 띄움 (inbox 없음, 프롬프트는 인자로)" "없음 그대로" \
  "$([ -e "$AW_HOME/workers/sy7/inbox" ] && echo 있음 || echo 없음) $(grep -x 그대로 "$SY/args")"
env AW_NO_SAY=1 PATH="$SY/bin:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" SAY_ARGS="$SY/args" "$AW" run -n sy8 -- $SC 그대로 >/dev/null 2>&1
aws wait sy8 --timeout 10 >/dev/null 2>&1
if [ -e "$AW_HOME/workers/sy8/inbox" ]; then ng "AW_NO_SAY 인데 inbox 를 만듦"; else ok "AW_NO_SAY=1 도 끔"; fi
aws run -n sy9 -- $SC --input-format text 그대로 >/dev/null 2>&1; aws wait sy9 --timeout 10 >/dev/null 2>&1
if [ -e "$AW_HOME/workers/sy9/inbox" ]; then ng "--input-format 을 줬는데 say 모드"; else ok "--input-format 을 직접 주면 그대로"; fi
aws run -n sy10 -f "$SY/spec.md" -- $SC '이것도' >/dev/null 2>&1; aws wait sy10 --timeout 10 >/dev/null 2>&1
if [ -e "$AW_HOME/workers/sy10/inbox" ]; then ng "파일과 인자 프롬프트를 같이 줬는데 say 모드"; else ok "파일과 인자 프롬프트를 같이 주면 그대로"; fi
aws run -n sy11 -- claude -p --output-format json 그대로 >/dev/null 2>&1; aws wait sy11 --timeout 10 >/dev/null 2>&1
if [ -e "$AW_HOME/workers/sy11/inbox" ]; then ng "stream-json 이 아닌데 say 모드"; else ok "stream-json 이 아니면 그대로"; fi
"$AW" run -n sy12 -- sleep 5 >/dev/null 2>&1
has "say 모드가 아닌 워커는 거절" "$("$AW" say sy12 -- 안녕 2>&1)" "도는 중에 메시지를 받지 않습니다"
"$AW" stop sy12 >/dev/null 2>&1

# aw stop 하면 tail 과 감시(say.sh)도 남지 않음 (감시는 1초마다 보므로 최대 3초 기다림)
aws run -n sy14 -- $SC 'SLEEP 먼저' >/dev/null 2>&1; waitfor 25 replayed sy14
aws stop sy14 >/dev/null 2>&1
no_tail() { ! pgrep -f "tail -n +1 -f $AW_HOME/workers/sy14/inbox" >/dev/null 2>&1 && ! pgrep -f "$AW_HOME/workers/sy14/say.sh" >/dev/null 2>&1; }
if waitfor 15 no_tail; then ok "aw stop 뒤에 tail·감시가 남지 않음"; else ng "aw stop 뒤에 tail 이나 감시가 남음"; fi

# claude 가 입력을 읽지 않고 바로 끝나도 워커는 끝남 (tail 이 남아 매달리지 않음)
printf '#!/bin/sh\necho "{\\"type\\":\\"result\\",\\"num_turns\\":1,\\"result\\":\\"bye\\"}"\nexit 3\n' > "$SY/bin/claude"
aws run -n sy13 -- $SC x >/dev/null 2>&1
fin sy13; aws wait sy13 --timeout 15 >/dev/null 2>&1; rc=$?
check "claude 가 입력을 안 읽고 끝나도 워커가 끝나고 그 코드를 그대로 남김 (wait 1, exit 3)" "1 3" "$rc $(cat "$AW_HOME/workers/sy13/exit" 2>/dev/null)"
if pgrep -f "tail -n +1 -f $AW_HOME/workers/sy13/inbox" >/dev/null 2>&1; then ng "tail 이 남음"; else ok "tail 이 남지 않음"; fi

# 이어하기도 say 모드 (새 프롬프트가 첫 메시지)
cat > "$SY/bin/claude" <<'FAKE'
#!/bin/sh
printf '%s\n' "$@" > "$SAY_ARGS"
while IFS= read -r line; do
  case "$line" in *'"type":"user"'*) ;; *) continue ;; esac
  printf '{"type":"user","message":{"role":"user","content":"x"},"isReplay":true}\n'
  printf '{"duration_api_ms":1,"type":"result","num_turns":1,"result":"ok","session_id":"SY1"}\n'
done
FAKE
aws resume sy1 -n sy1r -- 이어서 >/dev/null 2>&1; fin sy1r; aws wait sy1r --timeout 20 >/dev/null 2>&1
has_each "이어하기도 say 모드: 새 프롬프트를 첫 메시지로, --resume 세션으로" "$(head -1 "$AW_HOME/workers/sy1r/inbox" 2>/dev/null)" '"content":"이어서"' \
  "$(cat "$SY/args")" "SY1"
aws rm sy1 sy1r sy2 sy3 sy4 sy5 sy6 sy7 sy8 sy9 sy10 sy11 sy12 sy13 sy14 >/dev/null 2>&1

head_ "26. devin 은 which 실행 파일이 필요 (exec 가 쓸 셸을 외부 which 로 찾음)"
# 어느 컴퓨터에서든 which 가 없게, /usr/bin 과 /bin 에서 which 만 뺀 PATH 를 만듭니다.
NW="$TMPROOT/nowhich"; mkdir -p "$NW/bin" "$NW/fake" "$NW/with"
for f in /usr/bin/* /bin/*; do b=${f##*/}; [ "$b" = which ] && continue; [ -e "$NW/bin/$b" ] || ln -s "$f" "$NW/bin/$b" 2>/dev/null; done
printf '#!/bin/sh\necho devin-ran\n' > "$NW/fake/devin"; chmod +x "$NW/fake/devin"
printf '#!/bin/sh\ncommand -v "$1"\n' > "$NW/with/which"; chmod +x "$NW/with/which"
out=$(env PATH="$NW/fake:$NW/bin" "$AW" run -n nw1 --no-brief -- devin -p 작업 2>&1)
has "which 가 없으면 devin 을 띄울 때 알림" "$out" "which 실행 파일이 없어 devin 의 exec 가 셸을 못 찾습니다"
out=$(env PATH="$NW/with:$NW/fake:$NW/bin" "$AW" run -n nw2 --no-brief -- devin -p 작업 2>&1)
hasnt "which 가 있으면 알리지 않음" "$out" "which 실행 파일이 없어"
out=$(env PATH="$NW/fake:$NW/bin" "$AW" run -n nw3 -- true 2>&1)
hasnt "devin 이 아니면 알리지 않음" "$out" "which 실행 파일이 없어"
out=$(env HOME="$TMPROOT/nowhich-home" PATH="$NW/fake:$NW/bin" AW_DEFAULTS="$NO_DEFAULTS" "$AW" setup < /dev/null 2>&1)
has "aw setup: devin 이 있는데 which 가 없으면 알림" "$out" "which 실행 파일이 없어 devin 의 exec 가 셸을 못 찾습니다"
has "aw help agents: devin 의 which 주의" "$("$AW" help agents)" "sudo pacman -S which"
"$AW" wait nw1 nw2 nw3 >/dev/null 2>&1; "$AW" rm nw1 nw2 nw3 >/dev/null 2>&1

head_ "27. 이어하기: 원래 모델·수준 그대로, 갈래, 같은 세션 막기, 후보 (aw resume --fork / --list)"
RP="$TMPROOT/rp"; mkdir -p "$RP/bin" "$RP/slowbin" "$RP/codex/sessions/2026/10/03" "$RP/other"
printf '#!/bin/sh\nprintf "{\\"session_id\\":\\"PS1\\",\\"result\\":\\"ok\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RP/bin/claude"
printf '#!/bin/sh\nprintf "{\\"thread_id\\":\\"PT1\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RP/bin/codex"
printf '#!/bin/sh\nprintf "{\\"type\\":\\"metadata\\",\\"data\\":{\\"sessionId\\":\\"PK1\\"}}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RP/bin/kiro-cli"
printf '#!/bin/sh\nprintf "{\\"conversation_id\\":\\"PA1\\"}\\n"\nprintf "%%s\\n" "$@" >&2\n' > "$RP/bin/agy"
printf '#!/bin/sh\necho 텍스트만\nprintf "%%s\\n" "$@" >&2\n' > "$RP/bin/devin"
printf '#!/bin/sh\nsleep 30\n' > "$RP/bin/slow"
printf '#!/bin/sh\nsleep 30\nprintf "{\\"session_id\\":\\"PS1\\"}\\n"\n' > "$RP/slowbin/claude"
chmod +x "$RP/bin"/* "$RP/slowbin"/*
# codex 세션 파일: 마지막 turn_context 가 모델 gpt-old, 수준 medium
printf '%s\n' '{"type":"turn_context","payload":{"model":"gpt-old","effort":"medium","collaboration_mode":{"settings":{"model":"gpt-old","reasoning_effort":"medium"}}}}' \
  '{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":500000,"output_tokens":9000},"last_token_usage":{"input_tokens":90000,"cached_input_tokens":86000,"output_tokens":1000,"reasoning_output_tokens":300,"total_tokens":91000},"model_context_window":260000}}}' \
  > "$RP/codex/sessions/2026/10/03/rollout-2026-10-03T00-00-00-PT1.jsonl"
awp() { env PATH="$RP/bin:$PATH" AW_DEFAULTS="$RP/defaults" CODEX_HOME="$RP/codex" AW_BRIEF="$RP/no-brief" "$AW" "$@"; }
awps() { env PATH="$RP/slowbin:$RP/bin:$PATH" AW_DEFAULTS="$RP/defaults" CODEX_HOME="$RP/codex" AW_BRIEF="$RP/no-brief" "$AW" "$@"; }

# 기본값이 바뀌어도 원래 워커가 쓴 모델·수준으로 잇고, 다르면 알림
printf 'claude --model ca\nclaude --effort high\n' > "$RP/defaults"
awp run -n p-c -- claude -p --output-format json 원래 >/dev/null 2>&1; awp wait p-c >/dev/null 2>&1
printf 'claude --model cb\nclaude --effort low\nclaude --permission-mode bypassPermissions\n' > "$RP/defaults"
out=$(awp resume p-c -- 다음 2>&1); awp wait p-c-r1 >/dev/null 2>&1
check "기본값이 바뀌어도 원래 모델·수준으로 (모델·수준 줄은 안 붙고 다른 기본 옵션은 붙음)" \
  "$(printf -- '--resume\nPS1\n-p\n--output-format\njson\n--model\nca\n--effort\nhigh\n다음\n--permission-mode\nbypassPermissions')" \
  "$(awp errs p-c-r1)"
has_all "지금 기본값과 다르면 원래 것을 쓴다고 알리고 지금 기본값도 보임" "$out" "원래 워커 그대로 ca · high" "지금 기본값은 cb · low"
awp resume p-c-r1 -- 또 >/dev/null 2>&1; awp wait p-c-r2 >/dev/null 2>&1
has_all "이은 워커를 또 이어도 원래 모델·수준 (--model 은 하나)" "$(awp errs p-c-r2 | tr '\n' ' ')
count=$(awp errs p-c-r2 | grep -c -- '^--model$')" "--model ca --effort high 또" "count=1"
check "meta 에 이어한 출처와 세션" "$(printf 'resumed_from=p-c-r1\nsession=PS1')" "$(grep -E '^(resumed_from|session)=' "$AW_HOME/workers/p-c-r2/meta")"
has "aw status 에 이어한 출처" "$(awp status p-c-r2)" "p-c-r1 의 세션을 이음"
printf 'claude --model ca\nclaude --effort high\n' > "$RP/defaults"
out=$(awp resume p-c -n p-c-same -- 같음 2>&1); awp wait p-c-same >/dev/null 2>&1
hasnt "지금 기본값과 같으면 알리지 않음" "$out" "원래 워커 그대로"

# --model·--effort 로 일부러 바꿈
out=$(awp resume p-c -n p-c-o --model cz --effort max -- 바꿔 2>&1); awp wait p-c-o >/dev/null 2>&1
has_each "--model·--effort 로 바꿔 이으면 모델을 바꿔 캐시 없이 다시 읽는다고 알림" "$(awp errs p-c-o | tr '\n' ' ')" "--model cz --effort max 바꿔" "$out" "캐시 없이"
awp run -n p-d -- devin -p 원래 --model swe-2-max >/dev/null 2>&1; awp wait p-d >/dev/null 2>&1
if awp resume p-d --effort high -- x >/dev/null 2>&1; then ng "devin 에 --effort 를 받음"; else ok "devin 은 --effort 거절 (수준은 모델 이름에)"; fi
awp resume p-d -- 이어 >/dev/null 2>&1; awp wait p-d-r1 >/dev/null 2>&1
check "devin 도 원래 모델로" "$(printf -- '-p\n이어\n-c\n--model\nswe-2-max')" "$(awp errs p-d-r1)"

# 원래 워커에 모델 옵션이 없었으면 지금 기본 모델도 안 붙음 (CLI 기본·프로필 그대로)
printf 'claude --permission-mode bypassPermissions\n' > "$RP/defaults"
awp run -n p-n -- claude -p --output-format json 원래 >/dev/null 2>&1; awp wait p-n >/dev/null 2>&1
printf 'claude --permission-mode bypassPermissions\nclaude --model cn\n' > "$RP/defaults"
awp resume p-n -- 다음 >/dev/null 2>&1; awp wait p-n-r1 >/dev/null 2>&1
check "원래 모델 옵션이 없었으면 지금 기본 모델도 안 붙음" \
  "$(printf -- '--resume\nPS1\n-p\n--output-format\njson\n다음\n--permission-mode\nbypassPermissions')" "$(awp errs p-n-r1)"

# codex: 인자에 없는 모델·수준은 세션 파일(turn_context)에서. -c 는 model_reasoning_effort 만 걷음
printf 'codex --sandbox workspace-write\ncodex --model gpt-now\n' > "$RP/defaults"
awp run -n p-x --no-defaults -- codex exec --json -c model_reasoning_effort=high -c other=1 원래 >/dev/null 2>&1; awp wait p-x >/dev/null 2>&1
out=$(awp resume p-x -- 다음 2>&1); awp wait p-x-r1 >/dev/null 2>&1
check "codex: 모델은 세션 파일에서, 수준은 인자의 것, 다른 -c 는 남김 (기본 모델은 안 붙음)" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nPT1\n--json\n-c\nother=1\n--model\ngpt-old\n-c\nmodel_reasoning_effort=high\n다음')" \
  "$(awp errs p-x-r1)"
has "codex: 지금 기본 모델과 다르면 알림" "$out" "지금 기본값은 gpt-now"
printf 'codex --sandbox workspace-write\n' > "$RP/defaults"
awp run -n p-x2 -- codex exec --json 원래 >/dev/null 2>&1; awp wait p-x2 >/dev/null 2>&1
awp resume p-x2 -- 다음 >/dev/null 2>&1; awp wait p-x2-r1 >/dev/null 2>&1
check "codex: 인자에 없으면 모델·수준 모두 세션 파일에서" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nresume\nPT1\n--json\n--model\ngpt-old\n-c\nmodel_reasoning_effort=medium\n다음')" \
  "$(awp errs p-x2-r1)"

# 갈래 (--fork): claude 는 --fork-session, codex 는 exec fork. 원래 세션은 그대로
printf 'claude --model ca\n' > "$RP/defaults"
out=$(awp resume p-c --fork -- 갈래 2>&1); awp wait p-c-f1 >/dev/null 2>&1
check "claude 갈래: --fork-session, 이름 -f1" \
  "$(printf -- '--resume\nPS1\n--fork-session\n-p\n--output-format\njson\n--model\nca\n--effort\nhigh\n갈래')" \
  "$(awp errs p-c-f1)"
has "갈래라고 알림" "$out" "갈래: p-c → p-c-f1"
check "갈래는 meta 에 fork_of 만 (세션은 끝난 뒤 출력에서)" "fork_of=p-c" "$(grep -E '^(fork_of|resumed_from|session)=' "$AW_HOME/workers/p-c-f1/meta" | head -1)"
has "aw status 에 갈래" "$(awp status p-c-f1)" "p-c 의 세션에서 갈라짐"
awp resume p-c-f1 -- 갈래를이음 >/dev/null 2>&1; awp wait p-c-f1-r1 >/dev/null 2>&1
hasnt "갈래 워커를 이으면 다시 갈라지지 않음" "$(awp errs p-c-f1-r1)" "--fork-session"
check "갈래를 이은 이름은 갈래 이름 뒤에 -r1" 0 "$([ -d "$AW_HOME/workers/p-c-f1-r1" ]; printf '%s' "$?")"
awp resume p-c-f1-r1 --fork -- 또갈래 >/dev/null 2>&1; awp wait p-c-f2 >/dev/null 2>&1
check "갈래를 또 만들면 바탕 이름의 다음 -f" 0 "$([ -d "$AW_HOME/workers/p-c-f2" ]; printf '%s' "$?")"
printf 'codex --sandbox workspace-write\n' > "$RP/defaults"
awp resume p-x2 --fork -- 갈래 >/dev/null 2>&1; awp wait p-x2-f1 >/dev/null 2>&1
check "codex 갈래: exec fork, 기본 옵션은 fork 앞" \
  "$(printf -- 'exec\n--sandbox\nworkspace-write\nfork\nPT1\n--json\n--model\ngpt-old\n-c\nmodel_reasoning_effort=medium\n갈래')" \
  "$(awp errs p-x2-f1)"
awp resume p-x2-f1 -- 이어 >/dev/null 2>&1; awp wait p-x2-f1-r1 >/dev/null 2>&1
has "codex 갈래 워커를 이으면 exec resume" "$(awp errs p-x2-f1-r1 | tr '\n' ' ')" "workspace-write resume PT1 --json"
awp run -n p-k -- kiro-cli chat --output-format stream-json 원래 >/dev/null 2>&1; awp wait p-k >/dev/null 2>&1
out=$(awp resume p-k --fork -- x 2>&1); rc=$?
has_all "kiro-cli 갈래는 거절 (코드 1, 갈래는 claude·codex 만)" "$out
rc=$rc" "claude·codex 만" "rc=1"
if awp resume p-d --fork -- x >/dev/null 2>&1; then ng "devin 갈래를 받음"; else ok "devin 갈래는 거절"; fi

# 같은 세션을 쓰는 워커가 돌면 거절 (인자에 --resume 이 든 것, aw resume 이 meta 에 세션을 적은 것 둘 다)
awp run -n p-busy -- slow --resume PS1 >/dev/null 2>&1
out=$(awp resume p-c -n p-c-b -- x 2>&1); rc=$?
has_all "같은 세션을 쓰는 워커가 돌면 거절 (코드 1), 그 워커와 갈래를 알림" "$out
rc=$rc" "p-busy 가 같은 세션(PS1)" "--fork" "rc=1"
awp resume p-c --fork -n p-c-fb -- x >/dev/null 2>&1
check "같은 세션이 돌아도 갈래는 됨" 0 "$?"
awp stop p-busy >/dev/null 2>&1
awps resume p-c -n p-c-slow -- 오래 >/dev/null 2>&1
out=$(awp resume p-c -n p-c-b2 -- x 2>&1); rc=$?
has_all "aw resume 으로 띄워 도는 워커가 있으면 (meta 의 세션) 그 워커를 알리고 거절 (코드 1)" "$out
rc=$rc" "p-c-slow 가 같은 세션" "rc=1"
awp stop p-c-slow >/dev/null 2>&1
awp resume p-c -n p-c-after -- 끝난뒤 >/dev/null 2>&1
check "끝난 뒤에는 이음" 0 "$?"
awp wait p-c-fb p-c-after >/dev/null 2>&1

# 후보 보기 (aw resume --list). 다른 AW_HOME 에서 출력을 꾸며 넣어 봅니다.
awl() { env AW_HOME="$RP/home2" PATH="$RP/bin:$PATH" AW_DEFAULTS="$RP/ldefaults" CODEX_HOME="$RP/codex" AW_BRIEF="$RP/no-brief" "$AW" "$@"; }
LW="$RP/home2/workers"
lmk() { # <이름> <끝난 지 초> <out 내용>  (meta 의 세션은 지워서 out 에서 다시 찾게 함)
  printf '%s\n' "$3" > "$LW/$1/out"
  grep -v '^session=' "$LW/$1/meta" > "$LW/$1/meta.t"; mv "$LW/$1/meta.t" "$LW/$1/meta"
  printf '%s\n' $(( $(date +%s) - $2 )) > "$LW/$1/finished"
}
printf 'claude --model ca\nkiro-cli --model km\n' > "$RP/ldefaults"
awl run -n l-c1 -- claude -p --output-format stream-json --verbose '첫 작업 첫 줄
둘째 줄' >/dev/null 2>&1
awl run -n l-c2 -- claude -p --output-format json 옛것 >/dev/null 2>&1
awl run -n l-c3 -- claude -p --output-format json --model cb 다른세션 >/dev/null 2>&1
awl run -n l-x -- codex exec --json 코덱스작업 >/dev/null 2>&1
awl run -n l-k -- kiro-cli chat --output-format stream-json 키로작업 >/dev/null 2>&1
awl run -n l-o -d "$RP/other" -- claude -p --output-format json 다른곳 >/dev/null 2>&1
awl wait l-c1 l-c2 l-c3 l-x l-k l-o --timeout 20 >/dev/null 2>&1
U1H='"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":2000}'
lmk l-c1 570 "$(printf '%s\n' '{"type":"system","subtype":"init","session_id":"LS1","model":"claude-x"}' \
  '{"type":"result","session_id":"LS1","usage":{"input_tokens":20,"cache_read_input_tokens":90000,"cache_creation_input_tokens":4000,"output_tokens":900,'"$U1H"',"iterations":[{"input_tokens":10,"output_tokens":400,"cache_read_input_tokens":30000,"cache_creation_input_tokens":2000,'"$U1H"'},{"input_tokens":10,"output_tokens":500,"cache_read_input_tokens":32000,"cache_creation_input_tokens":2000,'"$U1H"'}]},"modelUsage":{"claude-x":{"inputTokens":20,"cacheReadInputTokens":90000}}}')"
lmk l-c2 1200 '{"type":"result","session_id":"LS1","usage":{"input_tokens":5,"cache_read_input_tokens":100,"cache_creation_input_tokens":0,"output_tokens":5}}'
lmk l-c3 600 '{"type":"result","session_id":"LS3","usage":{"input_tokens":5,"cache_read_input_tokens":20000,"cache_creation_input_tokens":3000,"output_tokens":5,"cache_creation":{"ephemeral_5m_input_tokens":3000,"ephemeral_1h_input_tokens":0}}}'
lmk l-x 100 '{"type":"thread.started","thread_id":"PT1"}'
lmk l-k 300 '{"type":"sessionUpdate","sessionId":"LK1","contextUsage":{"usagePercentage":12.4}}'
lmk l-o 50 '{"type":"result","session_id":"LO1","usage":{"input_tokens":1,"cache_read_input_tokens":1,"cache_creation_input_tokens":0,"output_tokens":1}}'
awl run -n l-busy -- slow --resume LS3 >/dev/null 2>&1
out=$(awl resume --list 2>&1)
has_all "후보: claude 1시간 캐시면 살아 있을 것과 남은 시간, 마지막 요청의 문맥, 원래 모델·수준과 지금 기본값, 같은 세션은 마지막 워커만, codex 모델·수준은 세션 파일에서, 작업은 첫 줄만" "$out" \
  "캐시 살아 있을 것 (약 50분 남음)" "문맥 35K" "l-c1   claude · ca · 수준 CLI 기본" "지금 기본값과 같음" "!l-c2" "l-x   codex · gpt-old · medium" "!둘째 줄"
c3=$(printf '%s' "$out" | grep -A1 '^l-c3')
has_each "후보 l-c3: 5분짜리 캐시면 10분 뒤 식었을 것, 기본값과 다르면 지금 기본값, 같은 세션을 쓰는 도는 워커" "$c3" "캐시 식었을 것" \
  "$c3" "지금 기본값과 다름 (ca · CLI 기본)" "$(printf '%s' "$out" | grep -A3 '^l-c3')" "도는 중: l-busy"
has_each "후보: codex 는 30분 안이면 살아 있을 것과 창의 %, kiro-cli 는 문맥 % 만 (캐시 모름), 작업 첫 줄, 최근에 끝난 순 (l-o 가 맨 위)" \
  "$(printf '%s' "$out" | grep -A1 '^l-x')" "문맥 91K (창의 35%)" \
  "$(printf '%s' "$out" | grep -A1 '^l-k')" "캐시 모름 (kiro-cli 는 캐시 수치를 안 냄) · 문맥 창의 12%" \
  "$(printf '%s' "$out" | grep -A2 '^l-c1')" "첫 작업 첫 줄" "$(printf '%s' "$out" | grep -E '^l-' | head -1)" "l-o"
has_all "후보 -d: 그 경로 아래만" "$(awl resume --list -d "$RP/other" 2>&1)" "l-o" "!l-c1"
has_all "후보 --agent: 그 에이전트만" "$(awl resume --list --agent codex 2>&1)" "l-x" "!l-c1"
js=$(awl resume --list --json 2>&1)
has_all "후보 --json: 모델·지금 기본값·같은지, 문맥, codex 창의 %, 도는 워커" "$js" \
  '"name":"l-c1","agent":"claude","profile":"default","state":"done","exit":"0","model":"ca","effort":"","defaults_model":"ca","defaults_effort":"","settings_match":"same"' \
  '"context_tokens":34510,"context_pct":null' '"context_tokens":91000,"context_pct":35' '"in_use_by":"l-busy"'
if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$js" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d) == 5, len(d)' 2>/dev/null \
    && ok "후보 --json 은 올바른 JSON (후보 5개)" || ng "후보 --json 이 JSON 이 아니거나 개수가 다름"
else skip 1 "python3 가 없어 후보 JSON 검사를 할 수 없음"
fi
check "후보가 없으면 그렇게 알림" "이어할 워커가 없습니다 (세션 ID 가 남은 끝난 워커가 없음, gemini)." "$(awl resume --list --agent gemini 2>&1)"
awl stop l-busy >/dev/null 2>&1
has "aw help resume: 언제 이을지와 근거" "$("$AW" help resume)" "언제 이으면 좋은가"
has "aw resume --help: --fork·--list" "$("$AW" resume --help)" "--list"
# 25절에서 띄워 둔 sy15: 붙이다 죽은 aw say 의 잠금이 남아도 감시가 치우고 입력을 닫아 끝남
fin sy15; aws wait sy15 --timeout 30 >/dev/null 2>&1; rc=$?
check "aw say: 오래 남은 잠금이 있어도 워커가 끝남 (25절에서 띄운 sy15)" 0 "$rc"
aws rm sy15 >/dev/null 2>&1
awp clean --all >/dev/null 2>&1; awl clean --all >/dev/null 2>&1

head_ "28. 여러 계정 (aw profile, codex 의 --profile, 계정 풀, 한도)"
# 가짜 HOME 에 기본 계정 폴더(~/.claude, ~/.codex)를 두고 가짜 claude·codex 로 시험합니다.
PH="$TMPROOT/ph"; mkdir -p "$PH/bin" "$PH/.claude/skills" "$PH/.codex/skills"
printf '{}\n' > "$PH/.claude/settings.json"; printf '{}\n' > "$PH/.claude/.credentials.json"
printf 'model = "gpt-x"\nmodel_reasoning_effort = "low"\n' > "$PH/.codex/config.toml"
printf '# aw gateway: og\nmodel = "m"\n' > "$PH/.codex/og.config.toml"
JWT=$(printf '%s' '{"email":"w@x.com","https://api.openai.com/auth":{"chatgpt_plan_type":"pro"}}' | base64 | tr -d '\n=' | tr '+/' '-_')
cat > "$PH/bin/claude" <<'FAKE'
#!/bin/sh
cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
if [ "$1 $2" = "auth status" ]; then
  if [ -s "$cfg/.credentials.json" ] || [ "${STUB_KEYCHAIN:-}" = "$cfg" ]; then printf '{"loggedIn":true,"email":"%s@x.com","orgName":"Org","subscriptionType":"max"}\n' "$(basename "$cfg")"; exit 0; fi
  printf '{"loggedIn":false}\n'; exit 1
fi
[ "$1 $2" = "auth login" ] && { printf '{}\n' > "$cfg/.credentials.json"; exit 0; }
printf '%s\n' "$@" >&2
n=$(date +%s)
printf '{"type":"rate_limit_event","rate_limit_info":{"status":"%s","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s},"seven_day":{"utilization":0.1,"resetsAt":%s}}}}\n' \
  "${STUB_STATUS:-allowed}" $((n + 3600)) "${STUB_UTIL:-0.5}" $((n + 3600)) $((n + 86400))
printf '{"type":"result","session_id":"%s","is_error":false}\n' "${STUB_SID:-CS1}"
printf 'CFG=%s\n' "${CLAUDE_CONFIG_DIR:-}"
[ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
[ "${STUB_FAIL:-0}" = 1 ] && exit 1
exit 0
FAKE
cat > "$PH/bin/codex" <<'FAKE'
#!/bin/sh
if [ "$1 $2" = "login status" ]; then [ -s "${CODEX_HOME:-$HOME/.codex}/auth.json" ] && { echo 'Logged in using ChatGPT'; exit 0; }; echo 'Not logged in'; exit 1; fi
printf '{"thread_id":"%s"}\n' "${STUB_TID:-TT1}"
printf 'CH=%s\n' "${CODEX_HOME:-}"
printf '%s\n' "$@" >&2
[ "${STUB_FAIL:-0}" = 1 ] && { echo "ERROR: You've hit your usage limit. Try again later." >&2; exit 1; }
exit 0
FAKE
chmod +x "$PH/bin"/*
awq() { env -u CLAUDE_PROFILE_ROOT -u CODEX_HOME -u CLAUDE_CONFIG_DIR -u AW_CLAUDE_PROFILE -u AW_CODEX_PROFILE \
  HOME="$PH" AW_HOME="$PH/awhome" AW_PROFILES="$PH/profiles" PATH="$PH/bin:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$PH/no-brief" "$@"; }
r28() { awq "$AW" wait "$1" >/dev/null 2>&1; awq "$AW" result "$1"; }
QW="$PH/awhome/workers"

# 계정 만들기: 폴더와 공유 링크 (계정마다 따로인 것은 링크하지 않음)
out=$(awq "$AW" profile add codex work </dev/null 2>&1)
has_all "codex 계정 만들기 (터미널이 아니면 로그인 명령을 안내)" "$out" "만듦: ~/.codex-profiles/work" "로그인: aw profile login codex work"
check "config.toml·세션(없으면 만들어)·설정 묶음(<이름>.config.toml)은 기본 폴더로 링크, auth.json 은 따로" \
  "$PH/.codex/config.toml|$PH/.codex/sessions|$PH/.codex/og.config.toml|" \
  "$(readlink "$PH/.codex-profiles/work/config.toml")|$(readlink "$PH/.codex-profiles/work/sessions")|$(readlink "$PH/.codex-profiles/work/og.config.toml")|$(ls -A "$PH/.codex-profiles/work" | grep -x auth.json)"
has "다시 만들면 빠진 링크만 채움" "$(awq "$AW" profile add codex work --no-login 2>&1)" "이미 있음"
if awq "$AW" profile add codex default --no-login >/dev/null 2>&1; then ng "default 를 계정 이름으로 받음"; else ok "default 는 계정 이름으로 못 씀"; fi
for rn in pool auto; do
  if awq "$AW" profile add codex $rn --no-login >/dev/null 2>&1; then ng "$rn 을 계정 이름으로 받음"; else ok "$rn 은 계정 이름으로 못 씀"; fi
done
if awq "$AW" profile add codex '../x' --no-login >/dev/null 2>&1; then ng "잘못된 이름을 받음"; else ok "잘못된 계정 이름은 거절"; fi
if awq "$AW" profile add gemini x --no-login >/dev/null 2>&1; then ng "claude·codex 가 아닌 것을 받음"; else ok "계정은 claude·codex 만"; fi
awq "$AW" profile add claude sub --no-login >/dev/null 2>&1
check "claude 계정: settings.json 링크 (claude-profiles 와 같은 목록), 대화 기록(projects)을 같이 씀" "$PH/.claude/settings.json|$PH/.claude/projects" \
  "$(readlink "$PH/.claude-profiles/sub/settings.json")|$(readlink "$PH/.claude-profiles/sub/projects")"
out=$(awq "$AW" profile login codex work </dev/null 2>&1); rc=$?
has_all "로그인은 터미널이 아니면 안내만 (코드 1)" "$out
rc=$rc" "aw profile login codex work" "rc=1"
# 로그인한 것처럼: 가짜 id_token (토큰 값은 aw 가 꺼내지 않고 이메일·요금제만 읽음)
printf '{"auth_mode":"chatgpt","tokens":{"id_token":"h.%s.s","refresh_token":"SECRET-RT"}}\n' "$JWT" > "$PH/.codex-profiles/work/auth.json"

# 목록
out=$(awq "$AW" profile 2>&1)
has_all "목록: codex 계정의 이메일·요금제 (id_token), claude 기본 계정 (auth status), 로그인 안 된 계정은 로그인 안내" "$out" \
  "w@x.com · ChatGPT pro" ".claude@x.com · Org · max" "로그인: aw profile login claude sub"
hasnt "목록: 토큰은 안 보임" "$out" "SECRET-RT"
has "목록: * 는 지금 쓰는 계정" "$(printf '%s\n' "$out" | grep -A3 '^codex 계정')" "* default"
has "목록: AW_CODEX_PROFILE 이면 그 계정에 *" "$(awq env AW_CODEX_PROFILE=work "$AW" profile codex -q 2>&1)" "* work"
js=$(awq "$AW" profile --json 2>&1)
has "--json: codex work 로그인됨" "$js" '"agent":"codex","name":"work","dir":"'"$PH"'/.codex-profiles/work","current":false,"in_pool":null,"logged_in":true,"email":"w@x.com","plan":"ChatGPT pro"'
if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$js" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d) == 4, d' 2>/dev/null \
    && ok "--json 은 올바른 JSON (계정 4개)" || ng "--json 이 JSON 이 아니거나 개수가 다름: $js"
else skip 1 "python3 가 없어 계정 JSON 검사를 할 수 없음"
fi

# 워커를 그 계정으로 (codex 는 CODEX_HOME)
awq "$AW" run -n q1 --profile work -- codex exec --json 일 >/dev/null 2>&1
check "codex --profile: CODEX_HOME 이 그 계정 폴더" "CH=$PH/.codex-profiles/work" "$(r28 q1 | grep '^CH=')"
check "meta 에 계정과 codex_home" "$(printf 'profile=work\ncodex_home=%s' "$PH/.codex-profiles/work")" "$(grep -E '^(profile|codex_home)=' "$QW/q1/meta")"
awq env AW_CODEX_PROFILE=work "$AW" run -n q2 -- codex exec --json 일 >/dev/null 2>&1
check "AW_CODEX_PROFILE 로 늘 그 계정" "CH=$PH/.codex-profiles/work" "$(r28 q2 | grep '^CH=')"
out=$(awq env CODEX_HOME="$PH/.codex-profiles/work" "$AW" run -n q3 -- codex exec --json 일 2>&1)
has_each "셸의 CODEX_HOME 이 계정 폴더면 그 계정으로 기록하고 어디서 온 계정인지 알림" "profile=$(sed -n 's/^profile=//p' "$QW/q3/meta")" "profile=work" \
  "$out" "codex 계정: work — CODEX_HOME 에서"
awq env AW_CODEX_PROFILE=work "$AW" run -n q4 --profile default -- codex exec --json 일 >/dev/null 2>&1
check "--profile default 는 기본 계정 (CODEX_HOME 을 지움)" "CH=" "$(r28 q4 | grep '^CH=')"
out=$(awq "$AW" run -n q5 --profile nosuch -- codex exec --json 일 2>&1); rc=$?
has_all "없는 계정은 거절하고 (코드 1) 만드는 법을 알림" "$out
rc=$rc" "aw profile add codex nosuch" "rc=1"
out=$(awq "$AW" run -n q6 --profile work -- sh -c true 2>&1)
has "claude·codex·agy 가 아니면 --profile 을 안 붙인다고 알림" "$out" "claude·codex·agy 의 계정"
awq "$AW" run -n q7 --profile sub -- claude -p --output-format json 일 >/dev/null 2>&1
check "claude --profile: CLAUDE_CONFIG_DIR" "CFG=$PH/.claude-profiles/sub" "$(r28 q7 | grep '^CFG=')"

# 이어하기: 원래 계정으로, --profile 로 다른 계정에서 같은 대화
mkdir -p "$PH/.codex/sessions/2026/10/08"
printf '%s\n' '{"type":"turn_context","payload":{"model":"gpt-x","effort":"low"}}' > "$PH/.codex/sessions/2026/10/08/rollout-2026-10-08T00-00-00-TT1.jsonl"
awq env AW_CODEX_PROFILE=other "$AW" resume q1 -n q1r -- 다음 >/dev/null 2>&1
check "이어하기는 원래 계정으로 (지금 셸의 AW_CODEX_PROFILE 을 안 따름)" "CH=$PH/.codex-profiles/work" "$(r28 q1r | grep '^CH=')"
has "계정 폴더의 세션 파일에서 원래 모델·수준을 읽음" "$(awq "$AW" errs q1r | tr '\n' ' ')" "--model gpt-x -c model_reasoning_effort=low 다음"
out=$(awq "$AW" resume q1 -n q1d --profile default -- 다음 2>&1)
check "--profile 로 다른 계정에서 같은 대화 (세션을 같이 써서 보임)" "CH=" "$(r28 q1d | grep '^CH=')"
has "계정이 바뀌었다고 알림 (캐시 따로)" "$out" "계정: work → default"
has "같은 세션으로" "$(awq "$AW" errs q1d | tr '\n' ' ')" "resume TT1"
out=$(awq "$AW" resume q1 -n q1p --profile pool -- 다음 2>&1)
has "이어하기 --profile pool: 계정 풀에서 고름" "$out" "계정 풀에서 고름:"
has "이어하기 --profile pool: 같은 세션으로" "$(awq "$AW" errs q1p | tr '\n' ' ')" "resume TT1"
has_all "이어하기 --profile auto(옛 이름)도 받고 바뀌었다고 알림" "$(awq "$AW" resume q1 -n q1a --profile auto -- 다음 2>&1)" \
  "계정 풀에서 고름:" "--profile auto 는 이름이 pool 로 바뀌었습니다"
mkdir -p "$PH/.codex-profiles/lone"; printf '{}\n' > "$PH/.codex-profiles/lone/auth.json"
out=$(awq "$AW" resume q1 -n q1l --profile lone -- 다음 2>&1); rc=$?
has_all "세션을 같이 쓰지 않는 계정이면 까닭과 고치는 법을 알리고 거절 (코드 1)" "$out
rc=$rc" "aw profile add codex lone" "rc=1"
rm -rf "$PH/.codex-profiles/lone"
awq "$AW" run -n q8 --profile sub -- claude -p --output-format json 일 >/dev/null 2>&1; awq "$AW" wait q8 >/dev/null 2>&1
out=$(awq "$AW" resume q8 -n q8d --profile default -- 다음 2>&1); rc=$?
check "claude: 대화 기록이 안 보이는 계정이면 거절" 1 "$rc"
mkdir -p "$PH/.claude/projects/-x"; printf '{}\n' > "$PH/.claude/projects/-x/CS1.jsonl"
out=$(awq "$AW" resume q8 -n q8d --profile default -- 다음 2>&1)
check "claude: 다른 계정에서 같은 대화 (projects 를 같이 씀)" "CFG=" "$(r28 q8d | grep '^CFG=')"

# 사용량과 계정 풀 (--profile pool)
F=$(( $(date +%s) + 86400 )); P=$(( $(date +%s) - 60 ))
awq env STUB_TID=UA "$AW" run -n u1 --profile default -- codex exec --json 일 >/dev/null 2>&1
awq env STUB_TID=UB "$AW" run -n u2 --profile work -- codex exec --json 일 >/dev/null 2>&1
awq "$AW" wait u1 u2 >/dev/null 2>&1
printf '{"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":90.0,"window_minutes":10080,"resets_at":%s},"secondary":null}}}\n' "$F" \
  > "$PH/.codex/sessions/2026/10/08/rollout-2026-10-08T00-00-01-UA.jsonl"
printf '{"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":20.0,"window_minutes":10080,"resets_at":%s},"secondary":{"used_percent":70.0,"window_minutes":300,"resets_at":%s}}}}\n' "$F" "$P" \
  > "$PH/.codex/sessions/2026/10/08/rollout-2026-10-08T00-00-02-UB.jsonl"
out=$(awq "$AW" profile codex -q 2>&1)
has "사용량: codex 주간 사용률" "$(printf '%s\n' "$out" | grep ' default ')" "7일 90%"
has_all "사용량: 창이 둘이면 둘 다, 초기화 시각이 지난 창은 0%" "$(printf '%s\n' "$out" | grep ' work ')" "5시간 0%(초기화됨)" "7일 20%"
out=$(awq "$AW" run -n u3 --profile pool -- codex exec --json 일 2>&1)
has "pool: 사용량이 가장 적은 계정" "$out" "계정 풀에서 고름: work"
check "pool: meta 에 고른 계정" "$(printf 'profile=work\nprofile_pool=1')" "$(grep -E '^profile(_pool)?=' "$QW/u3/meta")"
# 0.25 까지의 이름 auto 도 받고, 이름이 바뀌었다고 알립니다 (claude·codex 의 auto 모드와 헷갈려 바꿈)
has_all "옛 이름 --profile auto 도 계정 풀에서 고르고 바뀌었다고 알림" "$(awq "$AW" run -n u3a --profile auto -- codex exec --json 일 2>&1)" \
  "계정 풀에서 고름: work" "--profile auto 는 이름이 pool 로 바뀌었습니다"
has_all "AW_CODEX_PROFILE=auto 도 받고 그 변수를 짚어 알림" "$(awq env AW_CODEX_PROFILE=auto "$AW" run -n u3e -- codex exec --json 일 2>&1)" \
  "계정 풀에서 고름: work" "AW_CODEX_PROFILE auto 는 이름이 pool 로 바뀌었습니다"
has "후보 목록에 계정 (u2 는 work 계정의 세션 UB)" "$(awq "$AW" resume --list --agent codex 2>&1 | grep '^u2 ')" "· 계정 work"
printf '{}\n' > "$PH/.claude-profiles/sub/.credentials.json"
awq env STUB_UTIL=0.8 "$AW" run -n c1 -- claude -p --output-format json 일 >/dev/null 2>&1
awq env STUB_UTIL=0.3 STUB_SID=CS2 "$AW" run -n c2 --profile sub -- claude -p --output-format json 일 >/dev/null 2>&1
awq "$AW" wait c1 c2 >/dev/null 2>&1
out=$(awq "$AW" profile claude -q 2>&1)
has "사용량: claude 5시간·7일 (rate_limit_event)" "$(printf '%s\n' "$out" | grep ' default ')" "5시간 80% · 7일 10%"
has "사용량: 다른 계정" "$(printf '%s\n' "$out" | grep ' sub ')" "5시간 30%"
# 도는 워커가 있어도 사용량을 끝까지 읽습니다. 이름순으로 먼저 오는 도는 워커(finished 파일 없음)에서 usage_scan 의
# 목록이 조용히 끊겨 다른 계정의 사용량이 "사용량 모름" 으로 보였습니다 (0.25.0~0.27.0).
awq env STUB_SLEEP=30 STUB_UTIL=0.9 "$AW" run -n a-running -- claude -p --output-format json 일 >/dev/null 2>&1
out=$(awq "$AW" profile claude -q 2>&1)
has "도는 워커가 있어도 다른 계정의 사용량을 읽음" "$(printf '%s\n' "$out" | grep ' sub ')" "5시간 30%"
awq "$AW" stop a-running >/dev/null 2>&1; awq "$AW" rm a-running >/dev/null 2>&1
has "pool: claude 도" "$(awq "$AW" run -n c4 --profile pool -- claude -p --output-format json 일 2>&1)" "계정 풀에서 고름: sub"

# 한도에 걸리면 알리고 다른 계정으로 잇는 법을 안내
awq env STUB_FAIL=1 STUB_STATUS=rejected STUB_SID=CS3 "$AW" run -n c3 -- claude -p --output-format json 일 >/dev/null 2>&1
has_all "한도에 걸리면 wait 이 알리고 다른 계정으로 잇는 법을 보임" "$(awq "$AW" wait c3 2>&1)" \
  "한도: claude 계정 default 이 한도에 걸린 것 같습니다" "aw resume c3 --profile pool"
has "aw status 에도" "$(awq "$AW" status c3 2>&1)" "한도에 걸린 것 같습니다"
has "거절된 계정은 사용량에 한도로" "$(awq "$AW" profile claude -q 2>&1 | grep ' default ')" "한도에 걸림"
awq env STUB_FAIL=1 STUB_TID=UC "$AW" run -n x3 --profile work -- codex exec --json 일 >/dev/null 2>&1
has "codex: 출력의 한도 문구로 알림" "$(awq "$AW" wait x3 2>&1)" "한도: codex 계정 work"
awq "$AW" run -n x4 -- sh -c 'echo 그냥 실패 >&2; exit 3' >/dev/null 2>&1
hasnt "한도와 상관없는 실패는 알리지 않음" "$(awq "$AW" wait x4 2>&1)" "한도:"

# 계정 풀과 --profile 없이 쓸 계정 (aw profile pool, use)
awq "$AW" profile pool claude default >/dev/null 2>&1
check "pool: 설정 파일에 저장" "claude pool default" "$(grep -v '^#' "$PH/profiles")"
has_all "pool: 풀 안에서만 고름 (사용량이 더 많아도), 후보가 모두 한도에 걸려 있었으면 경고" "$(awq "$AW" run -n p1 --profile pool -- claude -p --output-format json 일 2>&1)" \
  "계정 풀에서 고름: default" "후보 계정이 모두 한도에 걸려 있었습니다"
awq "$AW" profile pool claude sub >/dev/null 2>&1
check "pool 을 다시 정하면 그 줄을 바꿈" "claude pool sub" "$(grep -v '^#' "$PH/profiles")"
has "pool 보기" "$(awq "$AW" profile pool claude 2>&1)" "claude 계정 풀: sub"
has "pool 을 정하면 use 를 안내" "$(awq "$AW" profile pool claude sub 2>&1)" "aw profile use claude pool"
has "use pool" "$(awq "$AW" profile use claude pool 2>&1)" "--profile 없이 띄우는 claude 워커: pool"
has_all "use pool: --profile 없이도 풀에서 고름 (이름이 바뀌었다는 알림 없음)" "$(awq "$AW" run -n p2 -- claude -p --output-format json 일 2>&1)" \
  "계정 풀에서 고름: sub" "!이름이 pool 로 바뀌었습니다"
check "use pool: meta 에 고른 계정" "$(printf 'profile=sub\nprofile_pool=1')" "$(grep -E '^profile(_pool)?=' "$QW/p2/meta")"
has_all "목록 머리: --profile 없이 띄우면, 계정 풀" "$(awq "$AW" profile claude -q 2>&1)" \
  "--profile 없이 띄우면: pool   (aw profile use)" "계정 풀: sub   (aw profile pool claude)"
# 옛 aw 가 적어 둔 'use auto' 는 조용히 pool 로 봅니다. aw profile use claude auto 는 pool 로 적습니다.
sed 's/^claude use pool$/claude use auto/' "$PH/profiles" > "$PH/profiles.t" && mv "$PH/profiles.t" "$PH/profiles"
has_all "설정 파일의 옛 값 use auto 도 풀에서 고르고 알리지 않음" "$(awq "$AW" run -n p2o -- claude -p --output-format json 일 2>&1)" \
  "계정 풀에서 고름: sub" "!이름이 pool 로 바뀌었습니다"
has "옛 값도 목록에는 pool 로" "$(awq "$AW" profile claude -q 2>&1)" "--profile 없이 띄우면: pool"
has "use auto 는 바뀌었다고 알림" "$(awq "$AW" profile use claude auto 2>&1)" "auto 는 이름이 pool 로 바뀌었습니다"
check "use auto 는 pool 로 적음" "claude use pool" "$(grep '^claude use' "$PH/profiles")"
awq "$AW" profile use claude default >/dev/null 2>&1
awq env CLAUDE_CONFIG_DIR="$PH/.claude-profiles/sub" "$AW" run -n p3 -- claude -p --output-format json 일 >/dev/null 2>&1
check "use 는 셸의 CLAUDE_CONFIG_DIR(claude-use)보다 먼저" "CFG=" "$(r28 p3 | grep '^CFG=')"
awq env AW_CLAUDE_PROFILE=sub "$AW" run -n p4 -- claude -p --output-format json 일 >/dev/null 2>&1
check "AW_CLAUDE_PROFILE 은 use 보다 먼저" "CFG=$PH/.claude-profiles/sub" "$(r28 p4 | grep '^CFG=')"
has "AW_CLAUDE_PROFILE 이 있으면 use 를 정할 때 알림" "$(awq env AW_CLAUDE_PROFILE=sub "$AW" profile use claude default 2>&1)" "AW_CLAUDE_PROFILE=sub 가 이것보다 먼저"
has "use 보기와 출처" "$(awq "$AW" profile use claude 2>&1)" "default   (aw profile use)"
if awq "$AW" profile pool claude nosuch >/dev/null 2>&1; then ng "없는 계정을 풀에 넣음"; else ok "없는 계정은 풀에 못 넣음"; fi
for rn in pool auto; do
  if awq "$AW" profile pool claude $rn >/dev/null 2>&1; then ng "$rn 을 풀에 넣음"; else ok "$rn 은 풀에 못 넣음"; fi
done
if awq "$AW" profile use claude nosuch >/dev/null 2>&1; then ng "없는 계정을 use 로 둠"; else ok "없는 계정은 use 로 못 둠"; fi
rm -f "$PH/.claude-profiles/sub/.credentials.json"
awq "$AW" profile use claude pool >/dev/null 2>&1
out=$(awq "$AW" run -n p5 -- claude -p --output-format json 일 2>&1); rc=$?
has_all "풀에 로그인된 계정이 없으면 풀을 알리고 거절 (코드 1)" "$out
rc=$rc" "풀: sub" "rc=1"
# Linux 에서도 파일이 없는 macOS 계정의 로그인 여부를 두 경우 모두 검사합니다.
mkdir -p "$PH/mac"
printf '#!/bin/sh\necho Darwin\n' > "$PH/mac/uname"; chmod +x "$PH/mac/uname"
mac_pool() { awq env PATH="$PH/mac:$PH/bin:/usr/bin:/bin" STUB_KEYCHAIN="$1" "$AW" run -n p-keychain -- claude -p --output-format json 일; }
out=$(mac_pool '' 2>&1); rc=$?
has_all "macOS 에서 키체인에도 로그인하지 않은 계정은 풀에서 제외" "$out
rc=$rc" "풀: sub" "rc=1"
out=$(mac_pool "$PH/.claude-profiles/sub" 2>&1); rc=$?
has_all "macOS 에서 키체인에만 로그인한 계정도 풀에서 고름" "$out
rc=$rc" "계정 풀에서 고름: sub" "rc=0"
awq "$AW" wait p-keychain >/dev/null 2>&1
printf '{}\n' > "$PH/.claude-profiles/sub/.credentials.json"
awq "$AW" profile pool claude --clear >/dev/null 2>&1; awq "$AW" profile use claude --clear >/dev/null 2>&1
check "--clear 로 둘 다 지움" "" "$(grep -v '^#' "$PH/profiles")"
awq "$AW" profile pool codex work >/dev/null 2>&1
has_all "--json: 풀에 든 계정과 안 든 계정" "$(awq "$AW" profile codex -q --json 2>&1)" \
  '"name":"work","dir":"'"$PH"'/.codex-profiles/work","current":false,"in_pool":true' '"name":"default","dir":"'"$PH"'/.codex","current":true,"in_pool":false'
awq "$AW" profile pool codex default work >/dev/null 2>&1; awq "$AW" profile use codex work >/dev/null 2>&1

# 계정마다 기본 모델·수준 (aw profile set → 기본 옵션 파일의 '명령@계정' 줄)
awd() { awq env AW_DEFAULTS="$PH/defaults" "$@"; }
printf 'claude --model cg\nclaude --effort xhigh\ncodex --model gpt-g\n' > "$PH/defaults"
out=$(awd "$AW" profile set claude sub --model cs --effort high 2>&1)
has "set: 계정의 기본을 알림" "$out" "claude 계정 sub 의 기본: cs · high"
check "set: 기본 옵션 파일에 계정 줄" "$(printf 'claude@sub --model cs\nclaude@sub --effort high')" "$(grep '^claude@sub' "$PH/defaults")"
has "set 보기" "$(awd "$AW" profile set claude sub 2>&1)" "cs · high"
awd "$AW" run -n s1 --profile sub -- claude -p --output-format json 일 >/dev/null 2>&1; awd "$AW" wait s1 >/dev/null 2>&1
has_all "그 계정의 워커에 계정의 모델·수준 (일반 기본값은 안 붙음)" "$(awd "$AW" errs s1 | tr '\n' ' ')" "--model cs --effort high" "!cg"
awd "$AW" run -n s2 -- claude -p --output-format json 일 >/dev/null 2>&1; awd "$AW" wait s2 >/dev/null 2>&1
has "다른 계정(기본)은 일반 기본값" "$(awd "$AW" errs s2 | tr '\n' ' ')" "--model cg --effort xhigh"
awd "$AW" run -n s3 --profile sub -- claude -p --output-format json --model cx 일 >/dev/null 2>&1; awd "$AW" wait s3 >/dev/null 2>&1
has "--model 을 직접 주면 그게 먼저, 수준은 계정의 것" "$(awd "$AW" errs s3 | tr '\n' ' ')" "--model cx 일 --effort high"
awd "$AW" profile pool claude sub >/dev/null 2>&1
awd "$AW" run -n s4 --profile pool -- claude -p --output-format json 일 >/dev/null 2>&1; awd "$AW" wait s4 >/dev/null 2>&1
has "pool 로 고른 계정의 모델" "$(awd "$AW" errs s4 | tr '\n' ' ')" "--model cs --effort high"
awd "$AW" profile pool claude --clear >/dev/null 2>&1
awd "$AW" profile set claude sub --model cz >/dev/null 2>&1
check "모델만 바꾸면 그 줄만" "$(printf 'claude@sub --model cz\nclaude@sub --effort high')" "$(grep '^claude@sub' "$PH/defaults")"
out=$(awd "$AW" resume s1 -n s1r -- 다음 2>&1); awd "$AW" wait s1r >/dev/null 2>&1
has "이어하기는 원래 워커의 모델 (계정 기본이 바뀌어도)" "$(awd "$AW" errs s1r | tr '\n' ' ')" "--model cs --effort high 다음"
has "이어할 때 지금 계정 기본과 다르면 알림" "$out" "지금 기본값은 cz · high"
has "목록에 계정별 모델·수준" "$(awd "$AW" profile claude -q 2>&1)" "기본 모델·수준: cz · high"
has_all "--json 에 계정별 모델·수준" "$(awd "$AW" profile claude -q --json 2>&1)" '"name":"sub"' '"model":"cz","effort":"high"'
awd "$AW" profile set codex work --model gx --effort low >/dev/null 2>&1
check "codex 의 수준은 -c model_reasoning_effort=" "$(printf 'codex@work --model gx\ncodex@work -c model_reasoning_effort=low')" "$(grep '^codex@work' "$PH/defaults")"
awd "$AW" run -n s5 --profile work -- codex exec --json 일 >/dev/null 2>&1; awd "$AW" wait s5 >/dev/null 2>&1
has_all "codex 계정의 모델·수준 (일반 기본 모델은 안 붙음)" "$(awd "$AW" errs s5 | tr '\n' ' ')" "--model gx -c model_reasoning_effort=low" "!gpt-g"
awd "$AW" run -n s6 --profile work -- codex exec --json -c other=1 일 >/dev/null 2>&1; awd "$AW" wait s6 >/dev/null 2>&1
has "다른 키의 -c 가 있어도 수준 줄은 붙음" "$(awd "$AW" errs s6 | tr '\n' ' ')" "model_reasoning_effort=low"
awd "$AW" run -n s7 --profile work -- codex exec --json -c model_reasoning_effort=high 일 >/dev/null 2>&1; awd "$AW" wait s7 >/dev/null 2>&1
hasnt "같은 키를 직접 주면 수준 줄은 빠짐" "$(awd "$AW" errs s7 | tr '\n' ' ')" "model_reasoning_effort=low"
if awd "$AW" profile set claude nosuch --model x >/dev/null 2>&1; then ng "없는 계정에 set"; else ok "없는 계정은 set 거절"; fi
awd "$AW" profile set claude sub --clear >/dev/null 2>&1
check "--clear 로 계정 줄을 지움" "" "$(grep '^claude@sub' "$PH/defaults")"

# 지우기
out=$(awq "$AW" profile rm codex work </dev/null 2>&1); rc=$?
has_all "터미널이 아니면 --yes 를 안내하고 안 지움 (코드 1)" "$out
rc=$rc" "--yes" "rc=1"
out=$(awd "$AW" profile rm codex work --yes 2>&1)
check "지우면 풀과 use 에서도 뺌" "codex pool default" "$(grep -v '^#' "$PH/profiles")"
check "지우면 계정별 모델·수준 줄도 뺌" "" "$(grep '^codex@work' "$PH/defaults")"
has "뺐다고 알림" "$out" "계정 풀에서도 뺌: default"
check "지우면 계정 폴더가 사라짐" 1 "$([ -d "$PH/.codex-profiles/work" ]; printf '%s' "$?")"
check "같이 쓰던 원본은 그대로 (config.toml, 세션)" 0 "$([ -f "$PH/.codex/config.toml" ] && [ -f "$PH/.codex/sessions/2026/10/08/rollout-2026-10-08T00-00-00-TT1.jsonl" ]; printf '%s' "$?")"
if awq "$AW" profile rm codex default --yes >/dev/null 2>&1; then ng "기본 계정을 지움"; else ok "기본 계정은 안 지움"; fi
has "aw help profile" "$(awq "$AW" help profile)" "한도에 걸리면 다른 계정으로 같은 대화를"
awq "$AW" clean --all >/dev/null 2>&1

head_ "29. agy 사용량과 한도 알림 (agy -p /usage, AGY_ERROR)"
# agy 출력에는 한도가 없어서 agy -p /usage 로 묻습니다. 줄마다 묶음, 창, 남은 비율, 초기화 시각(UTC) (실측 1.5.10).
# 가짜 agy: /usage 면 사용량을, 아니면 워커처럼 돌고 STUB_AGY_FAIL 에 따라 한도·용량 오류를 냅니다.
GB="$TMPROOT/agybin"; mkdir -p "$GB"
cat > "$GB/agy" <<'FAKE'
#!/bin/sh
case "$*" in *'-p /usage'*)
  [ "${STUB_AGY_LOGIN:-1}" = 0 ] && { echo 'Fetching available models...'; echo 'Error: Please sign in to view available models. Launch the CLI without arguments to sign in.'; exit 1; }
  [ "${STUB_AGY_GARBLED:-0}" = 1 ] && { echo '알 수 없는 출력'; exit 0; }
  [ "${STUB_AGY_USAGE_FAIL:-0}" = 1 ] && { echo 'Error: network unreachable' >&2; exit 1; }
  printf 'Gemini Models\tWeekly Limit Remaining\t90%%\t2099-01-02T00:00:00Z\n'
  printf 'Gemini Models\tFive Hour Limit Remaining\t%s%%\t%s\n' "${STUB_AGY_REM5:-60}" "${STUB_AGY_RESET5:-2099-01-01T00:00:00Z}"
  printf 'Claude and GPT models\tWeekly Limit Remaining\t100%%\t2001-01-01T00:00:00Z\n'
  printf 'Gemini 4 Argon\tGemini 4 Argon Weekly Limit\t100%%\t2099-01-02T00:00:00Z\n'
  exit 0 ;;
esac
case "${STUB_AGY_FAIL:-}" in
  quota) # 실측 그대로 (1.5.10, Gemini 5시간 창을 다 썼을 때)
         printf '{"event":"result","result":{"status":"ERROR","response":"","error":"Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h56m50s.","finished_reason":"error"}}\n'
         echo 'error: Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h56m50s.' >&2
         echo 'AGY_ERROR: {"short_error":"RESOURCE_EXHAUSTED (code 429): Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h56m50s.","status":"RESOURCE_EXHAUSTED","error_code":429,"code_kind":"http","retryable":true,"error_id":"x"}' >&2; exit 3 ;;
  capacity) echo 'AGY_ERROR: {"status":"MODEL_CAPACITY_EXHAUSTED","code":503,"retryable":true}' >&2; exit 3 ;;
  other) printf '{"event":"step_update","step_update":{"text_delta":"RESOURCE_EXHAUSTED 를 처리하는 코드를 고쳤습니다"}}\n'
         printf '{"event":"result","result":{"status":"ERROR","response":"테스트가 실패했습니다"}}\n'; exit 1 ;;
esac
printf '{"event":"result","result":{"status":"SUCCESS","response":"ok"}}\n'
FAKE
chmod +x "$GB/agy"
awy() { env HOME="$PH" AW_HOME="$PH/awhome-agy" AW_PROFILES="$PH/profiles" PATH="$GB:$PH/bin:/usr/bin:/bin" \
  AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$PH/no-brief" "$@"; }

has_all "agy 줄: 로그인 됨, 묶음마다 5시간 먼저 남은 비율을 사용률로, 초기화 시각이 지난 창은 0%, Gemini 4 Argon 은 Argon 으로, 방금 물었다고 표시" \
  "$(awy "$AW" profile agy 2>&1)" "로그인 됨" "Gemini 5시간 40% · 7일 10%" "Claude·GPT 7일 0%(초기화됨)" "Argon 7일 0%" "(방금 물음)"
check "물은 결과를 캐시에 둠" "at" "$(cut -f1 "$PH/awhome-agy/usage/agy" | head -1)"
has "aw profile 기본 목록에도 agy (설치돼 있으면)" "$(awy "$AW" profile -q 2>&1)" "agy 계정"
hasnt "agy 가 없으면 기본 목록에 없음" "$(awq "$AW" profile -q 2>&1)" "agy 계정"
has "-q 는 묻지 않고 캐시를 보임" "$(STUB_AGY_REM5=0 awy "$AW" profile agy -q 2>&1)" "Gemini 5시간 40%"
case "$(awy "$AW" profile agy --json)" in *'"agent":"agy"'*'"logged_in":true'*'"usage_score":40'*) ok "--json: agy 줄과 점수(가장 높은 사용률)" ;; *) ng "--json 이상: $(awy "$AW" profile agy --json | tr '\n' ' ')" ;; esac
has_all "다 쓴 창에는 초기화까지 남은 시간" "$(STUB_AGY_REM5=0 awy "$AW" profile agy 2>&1)" "5시간 100%(" "뒤 초기화)"
has_all "로그인 안 됐으면 로그인 방법을 알리고 예전 사용량은 안 보임" "$(STUB_AGY_LOGIN=0 awy "$AW" profile agy 2>&1)" "로그인 안 됨" "aw profile login agy default" "!Gemini 5시간"
has "읽지 못하면 그렇게 알림" "$(STUB_AGY_GARBLED=1 awy "$AW" profile agy 2>&1)" "사용량을 읽지 못함"

# 한도에 걸려 끝난 워커: 오류 출력의 AGY_ERROR(RESOURCE_EXHAUSTED, 429)로 알아채고 그 자리에서 사용량을 물어 알림
awy env STUB_AGY_FAIL=quota "$AW" run -n gq -- agy --output-format stream-json -p=일 >/dev/null 2>&1
out=$(STUB_AGY_REM5=0 awy "$AW" wait gq 2>&1); rc=$?
has_all "한도로 끝난 워커는 실패 (1), 한도에 걸렸다고 그 자리에서 물은 사용량(다 쓴 창과 남은 시간)과 풀린 뒤 잇는 법을 알림" "$out
rc=$rc" "rc=1" "한도: agy 가 한도에 걸린 것 같습니다" "지금 사용량: Gemini 5시간 100%(" "aw resume gq -- '이어서 해줘'"
has "aw status 에도" "$(STUB_AGY_REM5=0 awy "$AW" status gq 2>&1)" "한도: agy 가 한도에 걸린 것 같습니다"
# 사용량을 묻다 실패해도(네트워크 등, agy 가 0 이 아닌 코드) aw wait 이 도중에 끝나지 않고 끝까지 알립니다.
awy env STUB_AGY_FAIL=quota "$AW" run -n gq2 -- agy --output-format stream-json -p=일 >/dev/null 2>&1
fin_in "$PH/awhome-agy" gq2; rm -f "$PH/awhome-agy/usage/agy"
out=$(STUB_AGY_USAGE_FAIL=1 awy "$AW" wait gq2 2>&1); rc=$?
has_all "사용량을 못 물어도 aw wait 은 워커의 코드대로 (1) 잇는 법까지 알림" "$out
rc=$rc" "rc=1" "aw resume gq2 -- '이어서 해줘'"
has "사용량을 못 물어도 aw profile agy 가 끝까지" "$(STUB_AGY_USAGE_FAIL=1 awy "$AW" profile agy 2>&1)" "사용량을 읽지 못함"
awy env STUB_AGY_FAIL=capacity "$AW" run -n gc -- agy --output-format stream-json -p=일 >/dev/null 2>&1
hasnt "서버 용량 부족(MODEL_CAPACITY_EXHAUSTED)은 계정 한도가 아님" "$(awy "$AW" wait gc 2>&1)" "한도:"
awy env STUB_AGY_FAIL=other "$AW" run -n go -- agy --output-format stream-json -p=일 >/dev/null 2>&1
hasnt "작업 내용 속 낱말(RESOURCE_EXHAUSTED)로는 알리지 않음" "$(awy "$AW" wait go 2>&1)" "한도:"
awy "$AW" run -n gs -- agy --output-format stream-json -p=일 >/dev/null 2>&1
hasnt "성공한 워커는 알리지 않음" "$(awy "$AW" wait gs 2>&1)" "한도:"
awy "$AW" clean --all >/dev/null 2>&1

head_ "30. agy 를 ACP 로 (aw run --acp, agy acp)"
# 가짜 agy acp: 실측(1.5.12)한 모양을 흉내 냅니다. 공백 없는 한 줄 JSON, 응답의 id 는 맨 끝, 입력이 닫히면 코드 0.
# 받은 줄은 $FAKE_AGY_LOG 에 남깁니다. acp 가 아니면 받은 인자를 그대로 찍습니다 (-p 로 띄웠는지 보려고).
AB="$TMPROOT/acpbin"; mkdir -p "$AB"
cat > "$AB/agy" <<'FAKE'
# 가짜 agy. agy acp 는 실측한 모양을 흉내 냅니다: 공백 없는 한 줄 JSON, id 는 맨 끝, 입력이 닫히면 코드 0.
# 받은 줄은 $FAKE_AGY_LOG 에 남깁니다. 프롬프트 글에 따라:
#   SLOW<n>  도구 호출을 알리고 n초 쉰 뒤 답   QUOTA  한도 오류   REFUSE  stopReason refusal
#   DIE      답하지 않고 끝남 (코드 0)        그 밖  "답:<글>" 을 두 조각으로
if [ "${1:-}" != acp ]; then printf '%s\n' "$@"; exit 0; fi
shift
printf 'args:%s\n' "$*" >> "${FAKE_AGY_LOG:-/dev/null}"
sid=fake-sid-1
upd() { printf '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"%s","update":%s}}\n' "$sid" "$1"; }
while IFS= read -r line; do
  printf '%s\n' "$line" >> "${FAKE_AGY_LOG:-/dev/null}"
  id=$(printf '%s\n' "$line" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')
  m=$(printf '%s\n' "$line" | sed -n 's/.*"method":"\([^"]*\)".*/\1/p')
  case "$m" in
    initialize) printf '{"jsonrpc":"2.0","result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}},"id":"%s"}\n' "$id" ;;
    session/new) printf '{"jsonrpc":"2.0","result":{"sessionId":"%s","models":{"currentModelId":"gemini-4-neon-high"}},"id":"%s"}\n' "$sid" "$id" ;;
    session/resume)
      upd '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"옛 답"}}'
      s=$(printf '%s\n' "$line" | sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p')
      case "$s" in
        bad-*) printf '{"jsonrpc":"2.0","error":{"code":-32603,"message":"Failed to read session %s; retry, or load it with session/load"},"id":"%s"}\n' "$s" "$id" ;;
        *) sid=$s; printf '{"jsonrpc":"2.0","result":{"sessionId":"%s"},"id":"%s"}\n' "$sid" "$id" ;;
      esac ;;
    session/load) # devin 처럼 앞 대화를 다시 흘린 뒤 응답
      sid=$(printf '%s\n' "$line" | sed -n 's/.*"sessionId":"\([^"]*\)".*/\1/p')
      upd '{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"옛 질문"}}'
      upd '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"옛 답"}}'
      printf '{"jsonrpc":"2.0","result":{"modes":{"currentModeId":"bypass"}},"id":"%s"}\n' "$id" ;;
    session/set_model)
      mo=$(printf '%s\n' "$line" | sed -n 's/.*"modelId":"\([^"]*\)".*/\1/p')
      case "$mo" in
        no-such*) printf '{"jsonrpc":"2.0","error":{"code":-32602,"message":"Unknown model ID: %s"},"id":"%s"}\n' "$mo" "$id" ;;
        *) printf '{"jsonrpc":"2.0","result":{},"id":"%s"}\n' "$id" ;;
      esac ;;
    session/set_config_option) printf '{"jsonrpc":"2.0","result":{"configOptions":[]},"id":"%s"}\n' "$id" ;;
    session/cancel) : ;;
    session/prompt)
      t=$(printf '%s\n' "$line" | sed -n 's/.*"text":"\(.*\)"}\]}}$/\1/p')
      case "$t" in
        *SLOW*)
          n=$(printf '%s' "$t" | sed -n 's/.*SLOW\([0-9]*\).*/\1/p')
          upd '{"sessionUpdate":"tool_call","toolCallId":"c1","status":"in_progress","kind":"execute","title":"sleep '"$n"'","rawInput":{"CommandLine":"sleep '"$n"'"}}'
          sleep "${n:-1}"
          upd '{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed"}'
          upd '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"느린 일 끝"}}'
          printf '{"jsonrpc":"2.0","result":{"stopReason":"end_turn"},"id":"%s"}\n' "$id" ;;
        *QUOTA*) printf '{"jsonrpc":"2.0","error":{"code":-32603,"message":"Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h56m50s."},"id":"%s"}\n' "$id" ;;
        *REFUSE*) printf '{"jsonrpc":"2.0","result":{"stopReason":"refusal"},"id":"%s"}\n' "$id" ;;
        *DIE*) exit 0 ;;
        *)
          upd '{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"생각"}}'
          upd '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"답:"}}'
          upd '{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"'"$t"'"}}'
          upd '{"sessionUpdate":"usage_update","used":100,"size":1000}'
          printf '{"jsonrpc":"2.0","result":{"stopReason":"end_turn","usage":{"totalTokens":100}},"id":"%s"}\n' "$id" ;;
      esac ;;
  esac
done
exit 0
FAKE
chmod +x "$AB/agy"
AH="$TMPROOT/awhome-acp"; AL="$TMPROOT/acp.log"; AWD="$TMPROOT/acp-work"; mkdir -p "$AWD"
awa() { env AW_HOME="$AH" PATH="$AB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$@"; }
DSP=--dangerously-skip-permissions

: > "$AL"
out=$(cd "$AWD" && awa "$AW" run -n ac1 --acp -- agy --output-format stream-json $DSP --model gemini-helium --effort high -p='안녕 "따옴표"' 2>&1)
# ACP 워커는 끝나는 데 1초 남짓 걸려서, 아래 워커들도 지금 같이 띄웁니다. 받은 줄은 따로 적게 해 $AL 에는 ac1 것만 남김
AL2="$TMPROOT/acp-ac2.log"; ALX="$TMPROOT/acp-other.log"; : > "$AL2"
awa env FAKE_AGY_LOG="$AL2" "$AW" run -n ac2 --acp -- agy $DSP --effort low -p=수준만 >/dev/null 2>&1
printf '파일 프롬프트\n둘째 줄' > "$TMPROOT/acp-spec.md"
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n ac3 --acp -f "$TMPROOT/acp-spec.md" -- agy $DSP >/dev/null 2>&1
# 실패: 에이전트는 코드 0 으로 끝나도 판정으로 실패. 오류 문구는 오류 출력에 남아 한도 알림이 알아봄
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n acq --acp -- agy $DSP -p=QUOTA >/dev/null 2>&1
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n acr --acp -- agy $DSP -p=REFUSE >/dev/null 2>&1
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n acd --acp -- agy $DSP -p=DIE >/dev/null 2>&1
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n acb --acp -- agy $DSP --conversation bad-1 -p=x >/dev/null 2>&1
has_all "ACP 로 띄웠다고 알림 (모델은 이름-수준 하나로), 기록된 명령은 agy … -p 그대로" "$out" \
  "ACP 로 띄움: agy acp --dangerously-skip-permissions, 모델 gemini-helium-high" "명령: agy --output-format stream-json"
fin_in "$AH" ac1; awa "$AW" wait ac1 --timeout 20 >/dev/null 2>&1
check "끝나면 성공 (판정 end_turn)" 0 "$?"
check "--field response: 마지막 턴의 답 조각을 이어 붙임" '답:안녕 "따옴표"' "$(awa "$AW" result ac1 --field response)"
check "--field status: -p 처럼 SUCCESS" SUCCESS "$(awa "$AW" result ac1 --field status)"
check "--field stopReason: 판정" end_turn "$(awa "$AW" result ac1 --field stopReason)"
check "meta: acp=1, 세션 ID" "1 fake-sid-1" "$(sed -n 's/^acp=//p' "$AH/workers/ac1/meta") $(sed -n 's/^session=//p' "$AH/workers/ac1/meta")"
has "agy acp 에 권한 우회만 넘김 (--model, -p 는 안 넘김)" "$(grep '^args:' "$AL")" "args:--dangerously-skip-permissions"
has "initialize 부터" "$(sed -n 2p "$AL")" '"id":"aw-init","method":"initialize"'
has_all "모델은 session/set_model 로, 프롬프트는 session/prompt 로 (JSON 이스케이프), --output-format 은 안 넘김, session/new 의 cwd 는 실행 디렉터리 그대로" "$(cat "$AL")" \
  '"method":"session/set_model","params":{"sessionId":"fake-sid-1","modelId":"gemini-helium-high"}' '"id":"aw-p1","method":"session/prompt"' "!output-format" "\"cwd\":\"$AWD\""
has "aw peek: 답" "$(awa "$AW" peek ac1 2>&1)" '답:안녕'
check "follow는 agy ACP의 생각 시작과 조각을 합친 답만 표시" \
  "$(printf '생각 중\n답:안녕 "따옴표"\nac1: done (종료 코드 0)')" "$(awa "$AW" follow ac1)"

fin_in "$AH" ac2; awa "$AW" wait ac2 --timeout 20 >/dev/null 2>&1
has_all "수준만 주면 설정 thought_level (set_model 은 안 보냄)" "$(cat "$AL2")" '"configId":"thought_level","value":"low"' "!set_model"

fin_in "$AH" ac3 acq acr acd acb
awa "$AW" wait ac3 --timeout 20 >/dev/null 2>&1
check "-f 파일이 첫 프롬프트 (줄바꿈 그대로)" "$(printf '답:파일 프롬프트\n둘째 줄')" "$(awa "$AW" result ac3 --field response)"
out=$(awa "$AW" wait acq --timeout 20 2>&1); rc=$?
check "ACP 오류 응답이면 실패" 1 "$rc"
has_all "실패 사유와 한도 알림" "$out" "ACP 요청이 오류로 끝남" "한도: agy 가 한도에 걸린 것 같습니다"
has "한도 문구는 오류 출력에" "$(awa "$AW" errs acq)" "aw acp: Individual quota reached"
awa "$AW" wait acr --timeout 20 >/dev/null 2>&1
check "stopReason refusal 이면 실패" 1 "$?"
has "실패 사유: 거절" "$(awa "$AW" status acr 2>&1)" "모델이 거절해 턴이 끝남"
awa "$AW" wait acd --timeout 20 >/dev/null 2>&1
check "답 없이 코드 0 으로 끝나도 실패" 1 "$?"
check "판정 없음" none "$(sed -n 's/^acp_result=//p' "$AH/workers/acd/meta")"
awa "$AW" wait acb --timeout 20 >/dev/null 2>&1
check "이을 세션을 못 읽으면 실패" 1 "$?"
has "그 오류 문구" "$(awa "$AW" errs acb)" "session/resume bad-1: Failed to read session"

# 옮기지 못하면 알리고 -p 로 (가짜 agy 는 acp 가 아니면 인자를 찍음)
out=$(awa "$AW" run -n acu --acp -- agy $DSP --settings '{}' -p=x 2>&1)
has "모르는 옵션이면 -p 로" "$out" "ACP 로 옮기지 못하는 옵션 --settings. -p 로 띄웁니다"
fin_in "$AH" acu; awa "$AW" wait acu --timeout 20 >/dev/null 2>&1
has "실제로 -p 로 돎" "$(awa "$AW" result acu)" "-p=x"
has "권한 우회가 없으면 -p 로" "$(awa "$AW" run -n acu2 --acp -- agy -p=x 2>&1)" "--dangerously-skip-permissions 가 없습니다"
has "ACP 에 없는 수준이면 -p 로" "$(awa "$AW" run -n acu3 --acp -- agy $DSP --effort max -p=x 2>&1)" "수준 max 은 ACP 에 없습니다"
has "agy·devin 이 아니면 알리고 그대로" "$(awa "$AW" run -n acu4 --acp -- sh -c 'echo hi' 2>&1)" "--acp: agy·devin 만 됩니다. 그대로 띄웁니다"
hasnt "AW_ACP=1 로 늘 켠 것이면 agy 가 아닌 워커에 알리지 않음" "$(AW_ACP=1 awa "$AW" run -n acu7 -- sh -c 'echo hi' 2>&1)" "--acp"
has "AW_ACP=1 로도" "$(AW_ACP=1 awa "$AW" run -n acu5 -- agy $DSP -p=x 2>&1)" "ACP 로 띄움"
hasnt "--no-acp 가 AW_ACP 를 이김" "$(AW_ACP=1 awa "$AW" run -n acu6 --no-acp -- agy $DSP -p=x 2>&1)" "ACP 로 띄움"
# 기본은 ACP (AW_ACP 가 없으면)
out=$(env -u AW_ACP AW_HOME="$AH" PATH="$AB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$AW" run -n acd1 -d "$AWD" -- agy $DSP -p=기본 2>&1)
has "AW_ACP 가 없으면 agy 는 ACP 로" "$out" "ACP 로 띄움"
out=$(env -u AW_ACP AW_HOME="$AH" PATH="$AB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$AW" run -n acd2 -d "$AWD" -- agy -p=권한없음 2>&1)
has_all "기본으로 켠 것이 못 옮기면 (ACP: …) 로 알림 (--acp 라고 하지 않음)" "$out" "(ACP: --dangerously-skip-permissions 가 없습니다" "!(--acp:"
# 큰 -f 파일도 한 줄 JSON 프롬프트로 (진짜 agy acp 는 4MB 한 줄도 받음, 실측). 위 워커들과 같이 기다립니다
head -c 400000 /dev/zero | tr '\0' y > "$TMPROOT/acp-big.md"
awa "$AW" run -n acbig --acp -f "$TMPROOT/acp-big.md" -- agy $DSP >/dev/null 2>&1
fin_in "$AH" acu2 acu3 acu4 acu5 acu6 acu7 acd1 acd2 acbig
awa "$AW" wait acu2 acu3 acu4 acu5 acu6 acu7 acd1 acd2 --timeout 20 >/dev/null 2>&1
check "기본 ACP 워커도 성공" 0 "$(cat "$AH/workers/acd1/exit")"
# --no-acp 로 띄운 워커는 이어서도 -p (기본이 ACP 라도)
env -u AW_ACP AW_HOME="$AH" PATH="$AB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$AW" run -n acn1 --no-acp -d "$AWD" -- agy $DSP -p=x >/dev/null 2>&1
fin_in "$AH" acn1; awa "$AW" wait acn1 --timeout 20 >/dev/null 2>&1
check "--no-acp 는 meta 에 acp=0" 0 "$(sed -n 's/^acp=//p' "$AH/workers/acn1/meta")"
printf 'session=sid-noacp\n' >> "$AH/workers/acn1/meta"
out=$(env -u AW_ACP AW_HOME="$AH" PATH="$AB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$AW" resume acn1 -- 이어 2>&1)
hasnt "--no-acp 워커는 이어서도 -p" "$out" "ACP 로 띄움"
fin_in "$AH" acn1-r1; awa "$AW" wait acn1-r1 --timeout 20 >/dev/null 2>&1
awa "$AW" wait acbig --timeout 30 >/dev/null 2>&1
check "400KB -f 파일도 ACP 로 (답 = 답: + 400000자)" 400005 "$(awa "$AW" result acbig --field response | wc -c | tr -d ' ')"

# aw say: 같은 세션에 session/prompt 를 더 보냄. --interrupt 는 session/cancel 먼저
# aci·acx 는 받은 줄 기록($AL)을 보지 않으므로 따로 적게 하고 acs 와 나란히 돌립니다 (SLOW 가 3초씩이라).
: > "$AL"
awa "$AW" run -n acs --acp -- agy $DSP -p='SLOW3 해' >/dev/null 2>&1
out=$(awa "$AW" say acs -- '둘째 "말"' 2>&1)
# --interrupt 는 끊긴 턴의 응답이 온 뒤에 보냄 (취소가 끝나기 전에 온 프롬프트는 agy 가 거절, 실측)
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n aci --acp -- agy $DSP -p='SLOW3 해' >/dev/null 2>&1
( awa "$AW" say aci --interrupt -- 바꿔 >/dev/null 2>&1 ) &
aci_say=$!
# aw stop: 그룹째 끊어 클라이언트와 tail 도 남지 않음
awa env FAKE_AGY_LOG="$ALX" "$AW" run -n acx --acp -- agy $DSP -p='SLOW30 해' >/dev/null 2>&1
has "aw say: 같은 턴에 합침" "$out" "같은 턴에 합쳐 이어 갑니다"
has "aw say --interrupt: 끊고 새 턴" "$(awa "$AW" say acs --interrupt -- 셋째 2>&1)" "session/cancel"
has "aw peek: 넣은 메시지" "$(awa "$AW" peek acs 2>&1)" "넣은 메시지 2개 (ACP"
fin_in "$AH" acs; awa "$AW" wait acs --timeout 20 >/dev/null 2>&1
check "넣은 것까지 마치고 성공" 0 "$?"
check "보낸 순서: 프롬프트, 넣은 것, 취소, 넣은 것" "session/prompt session/prompt session/cancel session/prompt" \
  "$(grep -o '"method":"session/[a-z]*"' "$AL" | sed 's/"method":"//; s/"$//' | grep -v 'session/new' | tr '\n' ' ' | sed 's/ $//')"
has "넣은 메시지의 id 는 차례로" "$(cat "$AL")" '"id":"aw-p3"'
check "답은 마지막 턴의 것" "답:셋째" "$(awa "$AW" result acs --field response)"
has "끝난 뒤에는 aw resume 으로" "$(awa "$AW" say acs -- 더 2>&1)" "이미 끝났습니다"
has_all "claude 줄은 넣지 않음 (jsonrpc 만, type user 없음)" "$(cat "$AH/workers/acs/inbox")" '"jsonrpc"' '!"type":"user"'
wait "$aci_say"
has "--interrupt 는 끊긴 턴의 응답을 기다렸다가 넣음" "$(cat "$AH/workers/aci/out")" '"id":"aw-p1"'
fin_in "$AH" aci; awa "$AW" wait aci --timeout 20 >/dev/null 2>&1
check "--interrupt 뒤 새 턴으로 성공" 0 "$?"
check "--interrupt 뒤의 답" "답:바꿔" "$(awa "$AW" result aci --field response)"
# acx 가 도구 호출(SLOW30)에 들어간 뒤에 끊습니다
waitfor 25 grep -q '"toolCallId":"c1"' "$AH/workers/acx/out"
awa "$AW" stop acx >/dev/null 2>&1
acx_left() { ps -eo args 2>/dev/null | grep -F "$AH/workers/acx/" | grep -v grep >/dev/null; }
no_acx() { ! acx_left; }
waitfor 10 no_acx
check "aw stop 하면 stopped" stopped "$(awa "$AW" list --json | sed -n 's/.*"name":"acx","state":"\([a-z]*\)".*/\1/p')"
if acx_left; then ng "aw stop 뒤에 클라이언트·tail 이 남음"; else ok "aw stop 이 클라이언트·tail 까지 끊음"; fi

# aw resume: ACP 로 띄운 워커는 이어서도 ACP. session/resume 뒤 모델을 다시 정함 (이은 세션은 기본값으로 돌아감)
: > "$AL"
out=$(awa "$AW" resume ac1 -- 이어서 2>&1)
# -p 로 돌던 워커도 --acp 로 이음 (대화 ID 가 ACP 세션 ID 와 같음, 실측). 받은 줄 기록을 보지 않아 따로 적고 나란히 돌림
printf 'session=old-p-sid\n' >> "$AH/workers/acu6/meta"
out6=$(awa env FAKE_AGY_LOG="$ALX" "$AW" resume acu6 --acp -- 이어 2>&1)
has "이어서도 ACP (세션을 이음)" "$out" "세션 fake-sid-1 이어서"
fin_in "$AH" ac1-r1; awa "$AW" wait ac1-r1 --timeout 20 >/dev/null 2>&1
check "이어하기 성공" 0 "$?"
has_all "session/resume 뒤 모델을 다시 정함" "$(cat "$AL")" '"method":"session/resume","params":{"sessionId":"fake-sid-1"' '"modelId":"gemini-helium-high"'
has_all "follow는 agy의 session/resume에서 다시 흘린 대화를 건너뜀" "$(awa "$AW" follow ac1-r1)" "답:이어서" "!옛 답"
hasnt "--no-acp 로 이으면 -p 로" "$(awa "$AW" resume ac1-r1 --no-acp -- 또 2>&1)" "ACP 로 띄움"
fin_in "$AH" ac1-r2; awa "$AW" wait ac1-r2 --timeout 20 >/dev/null 2>&1
has "-p 워커를 --acp 로 이음" "$out6" "세션 old-p-sid 이어서"
fin_in "$AH" acu6-r1; awa "$AW" wait acu6-r1 --timeout 20 >/dev/null 2>&1
check "-p 워커를 ACP 로 이어 성공" 0 "$?"

# agy 는 <, >, & 를 \u003c 처럼 씁니다 (실측). 답을 꺼낼 때 풀어 줌
printf '{"jsonrpc":"2.0","method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"a \\u003cb\\u003e \\u0026 \\uac00"}}}}\n{"jsonrpc":"2.0","result":{"stopReason":"end_turn"},"id":"aw-p1"}\n' > "$AH/workers/ac2/out"
check "\\u00XX 는 풀고 그 밖은 그대로" 'a <b> & \uac00' "$(awa "$AW" result ac2 --field response)"
printf '{"event":"result","result":{"status":"SUCCESS","response":"x\\u003cy\\u003e"}}\n' > "$AH/workers/acu/out"
check "agy -p 의 --field response 도" 'x<y>' "$(awa "$AW" result acu --field response)"

# devin: --acp 로 켤 때만 devin acp 로 (권한은 모드 bypass, 이어하기는 session/load)
DB="$TMPROOT/devacp"; mkdir -p "$DB"; cp "$AB/agy" "$DB/devin"
awd() { env AW_HOME="$AH" PATH="$DB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" "$@"; }
: > "$AL"
out=$(awd "$AW" run -n dv1 --acp -d "$AWD" -- devin -p '안녕 데빈' --permission-mode dangerous --respect-workspace-trust false --model swe-2-max 2>&1)
# 기본(AW_ACP 없음)이면 devin 도 ACP 로. 받은 줄 기록을 보지 않아 따로 적고 dv1 과 나란히 돌림
dv6out=$(env -u AW_ACP AW_HOME="$AH" PATH="$DB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$ALX" "$AW" run -n dv6 -d "$AWD" -- devin -p x --permission-mode dangerous 2>&1)
has "devin 도 --acp 면 ACP 로 (모델은 devin acp 의 시작 옵션)" "$out" "ACP 로 띄움: devin acp --model swe-2-max"
fin_in "$AH" dv1; awd "$AW" wait dv1 --timeout 20 >/dev/null 2>&1
check "devin ACP 성공" 0 "$?"
check "devin ACP 의 답" "답:안녕 데빈" "$(awd "$AW" result dv1 --field response)"
has "권한 우회는 모드 bypass 로" "$(cat "$AL")" '"configId":"mode","value":"bypass"'
hasnt "--permission-mode·--respect-workspace-trust 는 devin acp 에 넘기지 않음" "$(grep '^args:' "$AL")" "permission"
has "기본(AW_ACP 없음)이면 devin 도 ACP 로" "$dv6out" "ACP 로 띄움: devin acp"
fin_in "$AH" dv6; awd "$AW" wait dv6 --timeout 20 >/dev/null 2>&1
: > "$AL"
out=$(awd "$AW" resume dv1 -- 이어서 2>&1)
has "devin 은 이어서도 ACP" "$out" "세션 fake-sid-1 이어서"
fin_in "$AH" dv1-r1; awd "$AW" wait dv1-r1 --timeout 20 >/dev/null 2>&1
check "devin 이어하기 성공" 0 "$?"
has "devin 은 session/load 로 이음 (resume 이 없음)" "$(cat "$AL")" '"method":"session/load"'
check "다시 흘린 앞 대화는 답에 섞지 않음" "답:이어서" "$(awd "$AW" result dv1-r1 --field response)"
has_all "follow는 devin의 session/load에서 다시 흘린 대화를 건너뜀" "$(awd "$AW" follow dv1-r1)" "답:이어서" "!옛 답" "!옛 질문"
hasnt "AW_ACP=0 이면 devin 도 -p 로" "$(awd "$AW" run -n dv2 -d "$AWD" -- devin -p x --permission-mode dangerous 2>&1)" "ACP 로 띄움"
has "권한 우회가 없으면 -p 로" "$(awd "$AW" run -n dv3 --acp -d "$AWD" -- devin -p x 2>&1)" "--permission-mode dangerous 가 없습니다"
has "dangerous 가 아닌 권한 모드면 -p 로" "$(awd "$AW" run -n dv4 --acp -d "$AWD" -- devin -p x --permission-mode smart 2>&1)" "권한 모드 smart 은 ACP 로 옮기지 않습니다"
has "-c(가장 최근 대화)는 옮기지 못함" "$(awd "$AW" run -n dv5 --acp -d "$AWD" -- devin -c -p x --permission-mode dangerous 2>&1)" "ACP 로 옮기지 못하는 옵션 -c"
fin_in "$AH" dv2 dv3 dv4 dv5; awd "$AW" wait dv2 dv3 dv4 dv5 --timeout 20 >/dev/null 2>&1
# devin 은 도는 턴에 합친 프롬프트들이 턴 끝에 한꺼번에 응답합니다 (실측). 조각 없는 응답이 이어져도 답은 그 턴의 것
printf '%s\n' '{"jsonrpc":"2.0","method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"AAA BBB"}}}}' \
  '{"jsonrpc":"2.0","result":{"stopReason":"end_turn"},"id":"aw-p1"}' '{"jsonrpc":"2.0","result":{"stopReason":"end_turn"},"id":"aw-p2"}' > "$AH/workers/dv1/out"
check "합쳐진 턴의 답 (응답이 연달아 와도)" "AAA BBB" "$(awd "$AW" result dv1 --field response)"

# aw pick 이 고른 모델이 거부되면(session/set_model 의 Unknown model ID) 모델 없이 ACP 로 한 번 더 돎
cp "$AB/agy" "$PK/bin/agy"
printf 'agy Gemini.\n  no-such-model@high Only.\n' > "$AW_PICK"
printf 'agy --dangerously-skip-permissions\n' > "$TMPROOT/acp-defaults"
: > "$AL"
env AW_ACP=1 AW_HOME="$AH" AW_DEFAULTS="$TMPROOT/acp-defaults" FAKE_AGY_LOG="$AL" PATH="$PKPATH" "$AW" pick -n acpk -d "$AWD" -- '작업 해줘' >/dev/null 2>&1
fin_in "$AH" acpk; awa "$AW" wait acpk --timeout 20 >/dev/null 2>&1
check "모델이 거부돼도 ACP 로 다시 돌아 성공" 0 "$?"
has "첫 시도의 오류를 남김" "$(cat "$AH/workers/acpk/err.model" 2>/dev/null)" "Unknown model ID: no-such-model-high"
check "meta 에 되돌아간 기록" 1 "$(sed -n 's/^pick_fallback=//p' "$AH/workers/acpk/meta")"
check "두 번째도 ACP (initialize 두 번), 두 번째는 모델을 정하지 않음 (set_model 한 번)" "2 1" "$(grep -c '"method":"initialize"' "$AL") $(grep -c 'session/set_model' "$AL")"
check "답" "답:작업 해줘" "$(awa "$AW" result acpk --field response)"
rm -f "$PK/bin/agy"
awa "$AW" clean --all >/dev/null 2>&1

head_ "31. agy 여러 계정 (aw profile agy, --gemini_dir, 계정 풀)"
# agy 는 계정 폴더를 정하는 환경변수가 없어서 aw 가 명령에 --gemini_dir <폴더> 를 넣습니다 (ACP 는 --gemini-dir).
# 가짜 agy: 그 폴더의 antigravity-cli/antigravity-oauth-token 이 있으면 로그인된 것, rem5·remc 파일이 남은 비율,
# fail 파일이 있으면 한도 오류. 로그인 안 된 폴더의 /usage 는 실제처럼 주소를 찍고 60초 기다립니다.
YB="$TMPROOT/agyacct"; YH="$TMPROOT/yhome"; mkdir -p "$YB" "$YH/.gemini/antigravity-cli"
cat > "$YB/agy" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_AGY_ARGS"
gd="$HOME/.gemini"; acp=0; login=0; p=''
while [ $# -gt 0 ]; do
  case "$1" in
    acp) acp=1 ;;
    --login) login=1 ;;
    --gemini_dir | --gemini-dir) gd=$2; shift ;;
    -p) p=$2; shift ;;
    -p=*) p=${1#-p=} ;;
  esac
  shift
done
tok="$gd/antigravity-cli/antigravity-oauth-token"
if [ "$acp" = 1 ] && [ "$login" = 1 ]; then
  echo 'Open this link in a browser to log in with Google:'
  IFS= read -r code || code=''
  [ -n "$code" ] || { echo 'login cancelled: no authorization code was entered'; exit 0; }
  mkdir -p "$gd/antigravity-cli"; printf '{"token":{"access_token":"SECRET"},"id_token_email":"%s"}' "$code" > "$tok"; exit 0
fi
if [ "$p" = /usage ]; then
  if [ ! -s "$tok" ]; then echo 'Authentication required. Please visit the URL to log in:'; sleep 60; exit 1; fi
  r5=$(cat "$gd/rem5" 2>/dev/null || echo 60); [ -f "$gd/fail" ] && r5=0
  printf 'Gemini Models\tFive Hour Limit Remaining\t%s%%\t2099-01-01T00:00:00Z\n' "$r5"
  printf 'Claude and GPT models\tWeekly Limit Remaining\t%s%%\t2099-01-01T00:00:00Z\n' "$(cat "$gd/remc" 2>/dev/null || echo 100)"
  exit 0
fi
[ -s "$tok" ] || { echo 'Authentication required.' >&2; exit 1; }
mkdir -p "$gd/antigravity-cli/conversations"; : > "$gd/antigravity-cli/conversations/conv-y.db"
if [ -f "$gd/fail" ]; then
  printf '{"event":"result","result":{"status":"ERROR","response":"","conversation_id":"conv-y","error":"Individual quota reached."}}\n'
  echo 'AGY_ERROR: {"status":"RESOURCE_EXHAUSTED","error_code":429}' >&2; exit 3
fi
printf '{"event":"result","result":{"status":"SUCCESS","response":"from %s","conversation_id":"conv-y"}}\n' "${gd##*/}"
FAKE
chmod +x "$YB/agy"
printf '{"token":{"access_token":"SECRET"},"id_token_email":"me@example.com"}' > "$YH/.gemini/antigravity-cli/antigravity-oauth-token"
YA="$TMPROOT/yargs"; : > "$YA"
awg() { env HOME="$YH" AW_HOME="$YH/aw" AW_PROFILES="$YH/profiles" AW_DEFAULTS="$YH/defaults" AW_BRIEF="$TMPROOT/no-brief" \
  FAKE_AGY_ARGS="$YA" PATH="$YB:/usr/bin:/bin" "$@"; }
YP="$YH/.gemini-profiles"; export AGY_PROFILE_ROOT="$YP"   # 이 절은 HOME 을 바꿔 기본 위치(~/.gemini-profiles)를 씀

out=$(awg "$AW" profile add agy b --no-login 2>&1)
has_all "계정 폴더를 만들고, 본인 계정만이라고, 로그인은 agy acp --login 방식이라고 알림" "$out" "만듦: ~/.gemini-profiles/b" "본인 것만" "받은 코드를 붙여 넣음"
if [ -L "$YP/b/antigravity-cli/conversations" ]; then ok "대화 폴더는 기본 폴더로 링크 (antigravity-cli/ 아래)"; else ng "대화 폴더 링크 없음"; fi
if [ -L "$YP/b/antigravity-cli/antigravity-oauth-token" ] || [ -e "$YP/b/antigravity-cli/antigravity-oauth-token" ]; then ng "로그인 파일을 같이 씀"; else ok "로그인은 계정마다 따로"; fi
has "터미널이 아니면 로그인하지 않고 알림" "$(awg "$AW" profile login agy b </dev/null 2>&1)" "터미널에서 실행하세요"
st=$(date +%s); out=$(awg "$AW" profile agy 2>&1); el=$(( $(date +%s) - st ))
has_all "기본 계정은 로그인 파일의 이메일, 로그인 안 된 계정은 로그인 안내" "$out" "me@example.com" "로그인: aw profile login agy b"
if [ "$el" -lt 15 ]; then ok "로그인 안 된 계정의 /usage 를 60초 기다리지 않음 (${el}초)"; else ng "목록이 ${el}초 걸림"; fi
if [ -n "$tty_kind" ]; then
  out=$(printf 'b@example.com\n' | in_tty "env HOME='$YH' AW_HOME='$YH/aw' AW_PROFILES='$YH/profiles' AW_DEFAULTS='$YH/defaults' FAKE_AGY_ARGS='$YA' PATH='$YB:/usr/bin:/bin' '$AW' profile login agy b" 2>&1 | tr -d '\r')
  has "로그인: agy acp --gemini-dir <폴더> --login 뒤 사용량으로 확인" "$out" "로그인됨: agy b — b@example.com"
  has "agy acp --login 에 계정 폴더" "$(cat "$YA")" "acp --gemini-dir $YP/b --login"
else
  printf '{"id_token_email":"b@example.com"}' > "$YP/b/antigravity-cli/antigravity-oauth-token"; skip 2 "script 로 가상 터미널을 열 수 없어 agy 로그인 생략"
fi
# 로그인 안 된 기본 계정도 /usage 의 "Authentication required" 를 보면 바로 끊음
mv "$YH/.gemini/antigravity-cli/antigravity-oauth-token" "$YH/tok.bak"
st=$(date +%s); out=$(awg "$AW" profile agy 2>&1); el=$(( $(date +%s) - st ))
has "로그인 안 된 기본 계정" "$out" "로그인: aw profile login agy default"
if [ "$el" -lt 15 ]; then ok "Authentication required 를 보면 바로 끊음 (${el}초)"; else ng "기본 계정 확인이 ${el}초 걸림"; fi
mv "$YH/tok.bak" "$YH/.gemini/antigravity-cli/antigravity-oauth-token"

: > "$YA"
awg "$AW" run -n y1 --profile b -d "$TMPROOT" -- agy --output-format json -p=일 >/dev/null 2>&1
awg "$AW" wait y1 >/dev/null 2>&1
check "--profile b 로 돎" "from b" "$(awg "$AW" result y1 --field response)"
check "agy 명령 바로 뒤에 계정 폴더" "--gemini_dir $YP/b --output-format json -p=일" "$(tail -1 "$YA")"
check "meta 에 계정" b "$(sed -n 's/^profile=//p' "$YH/aw/workers/y1/meta")"
hasnt "기록(args.orig)에는 폴더를 넣지 않음" "$(cat "$YH/aw/workers/y1/args.orig")" "gemini_dir"
awg "$AW" run -n y0 -d "$TMPROOT" -- agy --output-format json -p=일 >/dev/null 2>&1; awg "$AW" wait y0 >/dev/null 2>&1
check "--profile 이 없으면 폴더를 넣지 않음" "--output-format json -p=일" "$(tail -1 "$YA")"
awg env AW_AGY_PROFILE=b "$AW" run -n y2 -d "$TMPROOT" -- agy --output-format json -p=일 >/dev/null 2>&1; awg "$AW" wait y2 >/dev/null 2>&1
check "AW_AGY_PROFILE" "from b" "$(awg "$AW" result y2 --field response)"
has "명령에 폴더를 이미 줬으면 그대로" "$(awg "$AW" run -n y3 --profile b -d "$TMPROOT" -- agy --gemini_dir /x -p=일 2>&1)" "넣지 않습니다"
awg "$AW" wait y3 >/dev/null 2>&1

# 계정 풀: 계정마다 /usage 로 물어 모델 묶음의 창으로 고름
echo 20 > "$YH/.gemini/rem5"; echo 90 > "$YP/b/rem5"; echo 0 > "$YP/b/remc"
rm -f "$YH/aw/usage/agy" "$YH/aw/usage/agy@"*   # 앞에서 물어 둔 것(10분 안이면 다시 안 물음)을 지워 새로 묻게 함
out=$(awg "$AW" run -n y4 --profile pool -d "$TMPROOT" -- agy --output-format json -p=일 2>&1)
has "Gemini 모델: Gemini 창이 여유 있는 b" "$out" "계정 풀에서 고름: b"
out=$(awg "$AW" run -n y5 --profile pool -d "$TMPROOT" -- agy --output-format json --model claude-sonnet-5-5 -p=일 2>&1)
has "Claude 모델: Claude·GPT 창이 여유 있는 default" "$out" "계정 풀에서 고름: default"
awg "$AW" profile pool agy b >/dev/null 2>&1; awg "$AW" profile use agy pool >/dev/null 2>&1
out=$(awg "$AW" run -n y6 -d "$TMPROOT" -- agy --output-format json --model claude-sonnet-5-5 -p=일 2>&1)
has "use pool 이면 --profile 없이도 풀에서 (풀에 b 만)" "$out" "계정 풀에서 고름: b"
awg "$AW" profile use agy --clear >/dev/null 2>&1; awg "$AW" profile pool agy --clear >/dev/null 2>&1
awg "$AW" wait y4 y5 y6 >/dev/null 2>&1

# 이어하기: 원래 계정, 또는 --profile 로 다른 계정 (대화 폴더를 같이 써서 보임)
: > "$YA"
awg "$AW" resume y1 -- 더 >/dev/null 2>&1; awg "$AW" wait y1-r1 >/dev/null 2>&1
check "이어하기는 원래 계정 (폴더 옵션은 하나)" "--gemini_dir $YP/b --conversation conv-y --output-format json -p=더" "$(tail -1 "$YA")"
out=$(awg "$AW" resume y1 --profile default -- 기본에서 2>&1); awg "$AW" wait y1-r2 >/dev/null 2>&1
has "다른 계정으로 이었다고 알림" "$out" "계정: b → default"
check "기본 계정으로 이으면 폴더 옵션이 없음" "--conversation conv-y --output-format json -p=기본에서" "$(tail -1 "$YA")"
awg "$AW" resume y1-r2 --profile b -- 다시 >/dev/null 2>&1; awg "$AW" wait y1-r2-r1 >/dev/null 2>&1
check "다시 b 로" "--gemini_dir $YP/b --conversation conv-y --output-format json -p=다시" "$(tail -1 "$YA")"
mkdir -p "$YP/nolink"
has "대화를 같이 쓰지 않는 폴더로는 잇지 않음" "$(awg "$AW" resume y1 --profile nolink -- x 2>&1)" "이 세션이 보이지 않습니다"

# 한도: 다른 계정이 있으면 그 계정으로 잇는 법을 알림
: > "$YP/b/fail"
awg "$AW" run -n y7 --profile b -d "$TMPROOT" -- agy --output-format json -p=일 >/dev/null 2>&1
has_all "한도: 걸린 계정 이름, 그 자리에서 물은 그 계정의 사용량, 다른 계정으로 잇는 법" "$(awg "$AW" wait y7 2>&1)" \
  "agy 계정 b 이 한도에 걸린 것 같습니다" "지금 사용량: Gemini 5시간 100%" "aw resume y7 --profile pool -- '이어서 해줘'"
# 그대로 따르면 한도에 걸린 b 가 아닌 계정으로 이어야 합니다. 사용량을 아직 안 물었어도(aw wait 없이) 그 계정은 뺍니다.
awg "$AW" run -n y9 --profile b -d "$TMPROOT" -- agy --output-format json -p=일 >/dev/null 2>&1
i=0; until [ -f "$YH/aw/workers/y9/exit" ] || [ $i -gt 50 ]; do i=$((i + 1)); sleep 0.2; done
printf 'at\t%s\nGemini\t5시간\t10\t4070908800\n' "$(date +%s)" > "$YH/aw/usage/agy@b"
has_all "한도에 걸린 계정은 풀에서 빼고 고르며 뺐다고 알림" "$(awg "$AW" resume y9 --profile pool -- 이어서 2>&1)" "계정 풀에서 고름: default" "한도에 걸린 b 는 뺌"
awg "$AW" wait y9-r1 >/dev/null 2>&1
check "다른 계정으로 이어 성공" "from .gemini" "$(awg "$AW" result y9-r1 --field response)"
rm -f "$YP/b/fail"

out=$(awg "$AW" profile set agy b --model gemini-4-argon --effort low 2>&1)
has "계정별 모델·수준" "$out" "agy 계정 b 의 기본"
has "기본 옵션 파일에 agy@b 줄" "$(cat "$YH/defaults" 2>/dev/null)" "agy@b"

# ACP 로 띄워도 같은 폴더 (agy acp 는 하이픈 철자)
: > "$AL"
env HOME="$YH" AW_HOME="$YH/aw" AW_PROFILES="$YH/profiles" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_AGY_LOG="$AL" PATH="$AB:/usr/bin:/bin" \
  "$AW" run -n y8 --acp --profile b -d "$AWD" -- agy $DSP -p=에이시피 >/dev/null 2>&1
fin_in "$YH/aw" y8; env HOME="$YH" AW_HOME="$YH/aw" "$AW" wait y8 --timeout 20 >/dev/null 2>&1
check "ACP 로 계정 폴더와 함께 성공" 0 "$?"
has "agy acp 에 --gemini-dir <계정 폴더>" "$(grep '^args:' "$AL")" "--gemini-dir $YP/b"

out=$(awg "$AW" profile rm agy b --yes 2>&1)
has "계정 폴더를 지움" "$out" "지움: ~/.gemini-profiles/b"
if [ -f "$YH/aw/usage/agy@b" ]; then ng "그 계정의 사용량 캐시가 남음"; else ok "그 계정의 사용량 캐시도 지움"; fi
if [ -d "$YH/.gemini/antigravity-cli/conversations" ]; then ok "같이 쓰던 대화 폴더 원본은 그대로"; else ng "원본 대화 폴더가 사라짐"; fi
awg "$AW" clean --all >/dev/null 2>&1

head_ "32. claude 의 긴 토큰 (aw profile token, CLAUDE_CODE_OAUTH_TOKEN, --no-token)"
# 가짜 claude: 워커 안에서 본 CLAUDE_CODE_OAUTH_TOKEN 을 워커 기록 밖($TKS/<워커>)에 적습니다.
# 토큰이 sk-ant-oat01-bad 면 실제처럼 401 로 끝납니다. auth status 는 토큰이 있으면 oauth_token 이라고만 답합니다.
TB="$TMPROOT/tokbin"; TKS="$TMPROOT/tokseen"; mkdir -p "$TB" "$TKS"
cat > "$TB/claude" <<'FAKE'
#!/bin/sh
if [ "${1:-}" = auth ]; then
  printf '%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-없음}" > "$TKS/auth-status"
  if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then echo '{"loggedIn":true,"authMethod":"oauth_token"}'
  else echo '{"loggedIn":true,"authMethod":"claude.ai","email":"me@example.com","subscriptionType":"max"}'; fi
  exit 0
fi
printf '%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-없음}" > "$TKS/${AW_WORKER:-x}"
if [ "${CLAUDE_CODE_OAUTH_TOKEN:-}" = sk-ant-oat01-bad ]; then
  echo 'API Error: 401 {"type":"error","error":{"type":"authentication_error","message":"Invalid bearer token"}}' >&2; exit 1
fi
printf '{"type":"result","subtype":"success","result":"ok","session_id":"tok-s1"}\n'
FAKE
chmod +x "$TB/claude"
awt() { env TKS="$TKS" PATH="$TB:/usr/bin:/bin" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" "$@"; }
seen() { cat "$TKS/$1" 2>/dev/null; }
GOOD=sk-ant-oat01-GOODtoken_123; SHELLTOK=sk-ant-oat01-SHELLtoken_9

awt "$AW" profile add claude tw --no-login >/dev/null 2>&1
awt "$AW" profile add claude tz --no-login >/dev/null 2>&1
out=$(printf '%s\n' "$GOOD" | awt "$AW" profile token claude tw 2>&1)
has "표준 입력으로 넣음 (가려서 알림)" "$out" "긴 토큰을 넣었습니다 (sk-a…_123"
hasnt "알림에 토큰 전체가 없음" "$out" "$GOOD"
check "토큰 파일은 나만 읽기" "600" "$(stat -c %a "$AW_TOKENS/claude@tw" 2>/dev/null || stat -f %Lp "$AW_TOKENS/claude@tw")"
has "인자로는 받지 않음" "$(awt "$AW" profile token claude tw "$GOOD" 2>&1)" "인자로 받지 않습니다"
has "API 키는 거절" "$(printf 'sk-ant-api03-x\n' | awt "$AW" profile token claude tz 2>&1)" "API 키"
has "모양이 다르면 거절" "$(printf 'hello\n' | awt "$AW" profile token claude tz 2>&1)" "모양"
has "없는 계정은 거절" "$(printf '%s\n' "$GOOD" | awt "$AW" profile token claude nope 2>&1)" "그런 claude 계정이 없습니다"
has "목록에 긴 토큰" "$(awt "$AW" profile claude -q 2>&1)" "긴 토큰"
case "$(awt "$AW" profile claude -q --json)" in *'"name":"tw"'*'"token":true'*) ok "--json 에 token" ;; *) ng "--json 의 token: $(awt "$AW" profile claude -q --json | tr '\n' ' ')" ;; esac

out=$(awt "$AW" run -n tk1 --profile tw -- claude -p --output-format json 일 2>&1); awt "$AW" wait tk1 >/dev/null 2>&1
check "그 계정의 워커는 저장한 토큰으로" "$GOOD" "$(seen tk1)"
has "저장한 긴 토큰으로 돈다고 알림" "$out" "저장한 긴 토큰으로"
check "meta 에는 auth=token 만" token "$(sed -n 's/^auth=//p' "$AW_HOME/workers/tk1/meta")"
if grep -rq "$GOOD" "$AW_HOME/workers/tk1"; then ng "워커 기록에 토큰이 남음"; else ok "워커 기록(launch.sh, meta, 명령)에 토큰이 없음"; fi
awt env CLAUDE_CODE_OAUTH_TOKEN="$SHELLTOK" "$AW" run -n tk2 --profile tw -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk2 >/dev/null 2>&1
check "셸의 토큰보다 그 계정에 넣은 것이 먼저" "$GOOD" "$(seen tk2)"
out=$(CLAUDE_CODE_OAUTH_TOKEN=$SHELLTOK awt "$AW" run -n tk3 --profile tz -- claude -p --output-format json 일 2>&1); awt "$AW" wait tk3 >/dev/null 2>&1
check "토큰을 안 넣은 계정이면 셸의 토큰을 지움 (그 계정의 로그인으로)" "없음" "$(seen tk3)"
has "셸의 토큰을 넘기지 않는다고 알림" "$out" "넘기지 않습니다"
awt env CLAUDE_CODE_OAUTH_TOKEN="$SHELLTOK" "$AW" run -n tk4 -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk4 >/dev/null 2>&1
check "기본 계정에 넣은 토큰이 없으면 셸의 토큰을 그대로" "$SHELLTOK" "$(seen tk4)"
awt "$AW" run -n tk5 --profile tw --no-token -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk5 >/dev/null 2>&1
check "--no-token 이면 로그인으로" "없음" "$(seen tk5)"
awt env AW_NO_TOKEN=1 "$AW" run -n tk6 --profile tw -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk6 >/dev/null 2>&1
check "AW_NO_TOKEN=1" "없음" "$(seen tk6)"
awt "$AW" run -n tk7 --profile tw -e ANTHROPIC_BASE_URL=http://127.0.0.1:9 -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk7 >/dev/null 2>&1
check "ANTHROPIC_BASE_URL 이 있으면 넣지 않음" "없음" "$(seen tk7)"
awt "$AW" run -n tk8 --profile tw -e CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-EXPLICIT -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk8 >/dev/null 2>&1
check "-e 로 직접 준 토큰은 그대로" "sk-ant-oat01-EXPLICIT" "$(seen tk8)"
mkdir -p "$CLAUDE_PROFILE_ROOT/gwx"; : > "$CLAUDE_PROFILE_ROOT/gwx/.aw-gateway"
awt env CLAUDE_CODE_OAUTH_TOKEN="$SHELLTOK" "$AW" run -n tk9 --profile gwx -- claude -p --output-format json 일 >/dev/null 2>&1; awt "$AW" wait tk9 >/dev/null 2>&1
check "게이트웨이 프로필에는 셸의 토큰도 넘기지 않음" "없음" "$(seen tk9)"
has "게이트웨이 프로필에는 토큰을 넣지 않음" "$(printf '%s\n' "$GOOD" | awt "$AW" profile token claude gwx 2>&1)" "게이트웨이"
rm -rf "$CLAUDE_PROFILE_ROOT/gwx"

# 이어하기: 같은 계정이면 다시 그 토큰, --no-token 으로 띄운 것은 그대로 로그인
awt "$AW" resume tk1 -- 더 >/dev/null 2>&1; awt "$AW" wait tk1-r1 >/dev/null 2>&1
check "이어서도 그 계정의 토큰" "$GOOD" "$(seen tk1-r1)"
awt "$AW" resume tk5 -- 더 >/dev/null 2>&1; awt "$AW" wait tk5-r1 >/dev/null 2>&1
check "--no-token 워커는 이어서도 로그인" "없음" "$(seen tk5-r1)"

# 거절된 토큰
printf 'sk-ant-oat01-bad\n' | awt "$AW" profile token claude tz >/dev/null 2>&1
awt "$AW" run -n tkb --profile tz -- claude -p --output-format json 일 >/dev/null 2>&1
out=$(awt "$AW" wait tkb 2>&1)
has "토큰이 거절되면 알림" "$out" "claude 계정 tz 에 저장한 긴 토큰이 거절된 것 같습니다"
has "aw status 에도" "$(awt "$AW" status tkb 2>&1)" "긴 토큰이 거절된"
hasnt "토큰 없이 돈 워커의 실패에는 알리지 않음" "$(awt "$AW" wait tk5 2>&1)" "긴 토큰"

# 계정의 로그인을 물을 때는 셸의 토큰을 지우고 물음 (그 폴더의 로그인을 보려고)
awt env CLAUDE_CODE_OAUTH_TOKEN="$SHELLTOK" "$AW" profile claude >/dev/null 2>&1
check "auth status 에 셸의 토큰을 넘기지 않음" "없음" "$(cat "$TKS/auth-status" 2>/dev/null)"

out=$(awt "$AW" profile token claude tz --clear 2>&1)
has "지움" "$out" "긴 토큰을 지웠습니다"
if [ -f "$AW_TOKENS/claude@tz" ]; then ng "--clear 뒤에도 파일이 남음"; else ok "--clear 는 파일을 지움"; fi
has "계정을 지우면 토큰도" "$(awt "$AW" profile rm claude tw --yes 2>&1)" "긴 토큰도 지움"
if [ -f "$AW_TOKENS/claude@tw" ]; then ng "계정을 지웠는데 토큰이 남음"; else ok "계정을 지우면 토큰 파일도 지움"; fi
awt "$AW" profile rm claude tz --yes >/dev/null 2>&1
awt "$AW" clean --all >/dev/null 2>&1

head_ "33. 기계용 보기 (aw status --json, aw list 필터, 없는 워커는 코드 4, 한도 사유)"
JH="$TMPROOT/jhome"; mkdir -p "$JH"
awj() { env AW_HOME="$JH" "$@"; }
awj "$AW" run -n j-ok --tag tg -- sh -c 'echo hi' >/dev/null 2>&1
awj "$AW" run -n j-fail -- sh -c 'exit 3' >/dev/null 2>&1
# --limit 은 띄운 시각(초) 순이라 다음 초가 될 때까지 기다림
s0=$(date +%s); while [ "$(date +%s)" = "$s0" ]; do sleep 0.1; done
awj "$AW" run -n j-run -- sh -c 'sleep 30' >/dev/null 2>&1
awj "$AW" wait j-ok j-fail --timeout 10 >/dev/null 2>&1
out=$(awj "$AW" status j-ok --json)
if command -v python3 >/dev/null 2>&1; then
  check "status --json 은 JSON 객체 하나" "j-ok done 0 tg sh" "$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["name"], d["state"], d["exit"], d["tag"], d["agent"])')"
  check "실패 사유 (한도가 아니면 exit)" "failed exit" "$(awj "$AW" status j-fail --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["state"], d["reason"])')"
  check "도는 워커" "running None None" "$(awj "$AW" status j-run --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["state"], d["reason"], d["limit"])')"
  check "list --json 은 배열, 옛 필드도 그대로" "3 True" "$(awj "$AW" list --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(len(d), all(k in d[0] for k in ("name","state","exit","started","finished","dir","session","cmd")))')"
  check "--state 로 거름" "j-fail" "$(awj "$AW" list --json --state failed | python3 -c 'import json,sys; print(" ".join(x["name"] for x in json.load(sys.stdin)))')"
  check "--state 여러 개" "j-fail j-run" "$(awj "$AW" list --json --state failed,running | python3 -c 'import json,sys; print(" ".join(x["name"] for x in json.load(sys.stdin)))')"
  check "--tag 로 거름" "j-ok" "$(awj "$AW" list --json --tag tg | python3 -c 'import json,sys; print(" ".join(x["name"] for x in json.load(sys.stdin)))')"
  check "--name 글롭" "j-fail j-ok" "$(awj "$AW" list --json --name 'j-[fo]*' | python3 -c 'import json,sys; print(" ".join(x["name"] for x in json.load(sys.stdin)))')"
  check "--limit 1 은 가장 최근 것" "j-run" "$(awj "$AW" list --json --limit 1 | python3 -c 'import json,sys; print(" ".join(x["name"] for x in json.load(sys.stdin)))')"
  check "맞는 게 없으면 빈 배열" "0" "$(awj "$AW" list --json --agent nope | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
else skip 10 "python3 가 없어 상태와 목록 JSON 검사를 할 수 없음"
fi
awj "$AW" status no-such --json >/dev/null 2>&1; check "없는 워커는 코드 4 (status)" 4 "$?"
awj "$AW" result no-such >/dev/null 2>&1; check "없는 워커는 코드 4 (result)" 4 "$?"
awj "$AW" wait no-such >/dev/null 2>&1; check "없는 워커는 코드 4 (wait)" 4 "$?"
awj "$AW" status 'bad/name' >/dev/null 2>&1; check "이름이 잘못되면 코드 1" 1 "$?"
has "사람용 목록도 그대로" "$(awj "$AW" list)" "j-fail             failed   3"
has_all "사람용 목록 필터" "$(awj "$AW" list --state running)" "j-run" "!j-ok"
# 한도: agy 의 한도 오류면 limit true, 풀리는 시각은 "Resets in" 에서 (끝난 시각 기준)
mkdir -p "$JH/fakebin"; printf '#!/bin/sh\necho "AGY_ERROR: {\\"status\\":\\"RESOURCE_EXHAUSTED\\",\\"error_code\\":429} Individual quota reached. Resets in 2h0m0s." >&2\nexit 3\n' > "$JH/fakebin/agy"; chmod +x "$JH/fakebin/agy"
env AW_HOME="$JH" PATH="$JH/fakebin:$PATH" AW_ACP=0 "$AW" run -n j-lim -- agy -p=x >/dev/null 2>&1
awj "$AW" wait j-lim --timeout 10 >/dev/null 2>&1
if command -v python3 >/dev/null 2>&1; then
  out=$(awj "$AW" status j-lim --json)
  check "한도면 limit true, reason limit" "True limit" "$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["limit"], d["reason"])')"
  fin=$(cat "$JH/workers/j-lim/finished")
  check "resets_at = 끝난 시각 + 2시간 (±2초)" ok "$(printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("ok" if abs(d["resets_at"] - ('"$fin"' + 7200)) <= 2 else d["resets_at"])')"
  check "한 번 본 결과는 meta 에 적어 둠" 1 "$(sed -n 's/^limit_checked=//p' "$JH/workers/j-lim/meta" | head -1)"
else skip 3 "python3 가 없어 한도 JSON 검사를 할 수 없음"
fi
awj "$AW" stop j-run >/dev/null 2>&1
awj "$AW" clean --all >/dev/null 2>&1

head_ "34. codex 의 aw say (턴이 끝나면 같은 세션으로 이어 돌림, --interrupt 는 끊고 바로)"
CB="$TMPROOT/chainbin"; CH="$TMPROOT/chainhome"; mkdir -p "$CB" "$CH"
cat > "$CB/codex" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_CODEX_LOG"
[ "${1:-}" = exec ] || exit 0; shift
tid=thr-new; p=''
while [ $# -gt 0 ]; do
  case "$1" in resume) tid=$2; shift ;; --model | -m | -c | --config | --sandbox | -s | --profile) shift ;; -*) ;; *) p=$1 ;; esac
  shift
done
printf '{"type":"thread.started","thread_id":"%s"}\n{"type":"turn.started"}\n' "$tid"
case "$p" in *SLOW*) trap 'exit 143' TERM; i=0; while [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done ;; esac
printf '{"type":"item.completed","item":{"id":"i1","type":"agent_message","text":"답:%s"}}\n{"type":"turn.completed"}\n' "$p"
FAKE
chmod +x "$CB/codex"; CL="$TMPROOT/chain.log"
awc() { env AW_HOME="$CH" PATH="$CB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" FAKE_CODEX_LOG="$CL" "$@"; }
: > "$CL"
has "codex 워커는 메시지를 받는다고 알림" "$(awc "$AW" run -n cx1 -- codex exec --json --model m1 -c model_reasoning_effort=high 'SLOW 일' 2>&1)" "지금 턴이 끝나면 같은 세션으로"
waitfor 25 grep -q '"type":"turn.started"' "$CH/workers/cx1/out"
has "받아 둠 (턴이 끝나면 넘김)" "$(awc "$AW" say cx1 -- '둘째 "말"' 2>&1)" "받아 두었습니다"
awc "$AW" say cx1 --interrupt -- 셋째 >/dev/null 2>&1
st=$(date +%s); awc "$AW" wait cx1 --timeout 30 >/dev/null 2>&1; rc=$?; el=$(( $(date +%s) - st ))
check "끊고 이어 돌려 성공" 0 "$rc"
if [ "$el" -lt 10 ]; then ok "--interrupt 는 도는 턴을 바로 끊음 (${el}초)"; else ng "--interrupt 가 ${el}초 걸림"; fi
check "같은 세션으로 차례대로, 모델·수준은 resume 뒤에" "$(printf '%s\n' "exec --json --model m1 -c model_reasoning_effort=high SLOW 일" "exec --json resume thr-new --model m1 -c model_reasoning_effort=high 둘째 \"말\"" "exec --json resume thr-new --model m1 -c model_reasoning_effort=high 셋째")" "$(cat "$CL")"
check "답은 마지막 것" "답:셋째" "$(awc "$AW" result cx1 --field text)"
has "넣은 수와 넘긴 수" "$(awc "$AW" status cx1)" "넣은 메시지 2개, 그중 전달 2개"
has "끝난 뒤에는 거절" "$(awc "$AW" say cx1 -- 늦음 2>&1)" "이미 끝났습니다"
awc "$AW" run -n cx2 --no-say -- codex exec --json x >/dev/null 2>&1
if [ -d "$CH/workers/cx2/chain.q" ]; then ng "--no-say 인데 받을 준비를 함"; else ok "--no-say 면 받지 않음"; fi
awc "$AW" clean --all >/dev/null 2>&1

head_ "35. 워커 교체 (aw handoff: 같은 폴더·worktree 에서 새 세션의 워커로)"
HB="$TMPROOT/hobin"; HH="$TMPROOT/hohome"; HR="$TMPROOT/horepo"; HL="$TMPROOT/ho.log"; mkdir -p "$HB" "$HR"
( cd "$HR" && git init -q && echo base > a.txt && git add a.txt && git -c user.email=x@y -c user.name=x commit -qm base )
# 한도에 걸려 끝나는 agy (-p), 이어하기를 아는 codex (resume <ID> 면 그 세션, SLOW 면 오래 돎, 표준 입력 '-' 는 기록)
cat > "$HB/agy" <<'FAKE'
#!/bin/sh
printf 'agy %s\n' "$*" >> "$HO_LOG"
echo 새 줄 >> b.txt
echo 'AGY_ERROR: {"status":"RESOURCE_EXHAUSTED","error_code":429} Resets in 1h0m0s.' >&2
exit 3
FAKE
cat > "$HB/codex" <<'FAKE'
#!/bin/sh
printf 'codex %s\n' "$*" >> "$HO_LOG"
[ "${1:-}" = exec ] || exit 0; shift
tid=t-$$; p=''
while [ $# -gt 0 ]; do
  case "$1" in resume) tid=$2; shift ;; --model | -m | -c | --sandbox) shift ;; -) p=$(cat); cp /dev/null "$HO_LOG.stdin"; printf '%s' "$p" > "$HO_LOG.stdin" ;; -*) ;; *) p=$1 ;; esac
  shift
done
printf '{"type":"thread.started","thread_id":"%s"}\n' "$tid"
case "$p" in *SLOW*) trap 'exit 143' TERM; i=0; while [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done ;; esac
printf '{"type":"item.completed","item":{"type":"agent_message","text":"메모:%s"}}\n{"type":"turn.completed"}\n' "$(printf '%s' "$p" | head -c 20)"
FAKE
chmod +x "$HB/agy" "$HB/codex"
awh() { env AW_HOME="$HH" PATH="$HB:$PATH" AW_DEFAULTS="$NO_DEFAULTS" AW_BRIEF="$TMPROOT/no-brief" AW_ACP=0 HO_LOG="$HL" "$@"; }
: > "$HL"
awh "$AW" run -n ho1 -d "$HR" -w feat/ho -- agy -p='README 를 고쳐 줘' >/dev/null 2>&1; awh "$AW" wait ho1 --timeout 10 >/dev/null 2>&1
: > "$HL"
out=$(awh "$AW" handoff ho1 --to codex:m2@high -n ho2 2>&1); rc=$?
check "한도에 걸린 워커에서 다른 에이전트로 넘김" 0 "$rc"
has_all "한도면 앞 워커에게 묻지 않고, 같은 worktree 에서 띄움" "$out" "한도에 걸려 끝남" "넘김: ho1 → ho2" ".aw-worktrees/ho1"
awh "$AW" wait ho2 --timeout 10 >/dev/null 2>&1
check "앞 워커(agy)는 다시 부르지 않고, 새 워커는 새 세션 (resume 없이 모델과 표준 입력)" "codex exec --json --model m2 -c model_reasoning_effort=high -" "$(cat "$HL")"
has_all "인계 메모: 원래 작업, 브랜치, 커밋 안 된 변경" "$(cat "$HL.stdin")" "이어받습니다" "README 를 고쳐 줘" "브랜치: feat/ho" "?? b.txt"
if command -v python3 >/dev/null 2>&1; then
  check "JSON: 넘긴 관계와 worktree 주인" "ho2 | ho1 feat/ho" "$(awh "$AW" status ho1 --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["handed_to"], end=" | ")'; awh "$AW" status ho2 --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["handed_from"], d["branch"])')"
else skip 1 "python3 가 없어 인계 JSON 검사를 할 수 없음"
fi
has "한 번 넘긴 워커는 다시 넘기지 않고 지금 일을 가진 워커를 알려 줌" "$(awh "$AW" handoff ho1 2>&1)" "지금 ho2 가 가지고 있습니다"
awh "$AW" rm ho1 >/dev/null 2>&1
if [ -d "$HR/.aw-worktrees/ho1" ]; then ok "앞 워커를 지워도 worktree 는 남음"; else ng "앞 워커를 지우니 worktree 가 사라짐"; fi
# 넘겨받은 워커를 또 넘기면 원래 작업만 (메모가 겹겹이 쌓이지 않음)
awh "$AW" handoff ho2 --no-ask -n ho3 >/dev/null 2>&1; awh "$AW" wait ho3 --timeout 10 >/dev/null 2>&1
check "다시 넘겨도 원래 작업은 처음 것 하나" 1 "$(grep -c '^README 를 고쳐 줘$' "$HH/workers/ho2/handoff.md")"
awh "$AW" rm ho2 >/dev/null 2>&1; awh "$AW" rm ho3 >/dev/null 2>&1
if [ -d "$HR/.aw-worktrees/ho1" ]; then ng "마지막 주인을 지웠는데 worktree 가 남음"; else ok "마지막 주인을 지우면 worktree 도 지움"; fi
# 끝난 워커(한도 아님)는 같은 세션을 이어 메모를 받고, 도는 워커는 끊고 받음
: > "$HL"
awh "$AW" run -n hc1 -d "$HR" -- codex exec --json 첫작업 >/dev/null 2>&1; awh "$AW" wait hc1 --timeout 10 >/dev/null 2>&1
out=$(awh "$AW" handoff hc1 -n hc2 2>&1); awh "$AW" wait hc2 --timeout 10 >/dev/null 2>&1
has_all "끝난 워커는 이어서 메모를 받음" "$out$(cat "$HH/workers/hc1/handoff.md")" "같은 세션을 이어" "## 앞 워커의 인계 메모" "메모:"
awh "$AW" run -n hr1 -d "$HR" -- codex exec --json 'SLOW 일' >/dev/null 2>&1; sleep 1
st=$(date +%s); out=$(awh "$AW" handoff hr1 -n hr2 2>&1); el=$(( $(date +%s) - st ))
has_all "도는 워커는 끊고 메모를 받은 뒤 넘김" "$out" "aw say --interrupt" "넘김: hr1 → hr2"
if [ "$el" -lt 10 ]; then ok "도는 워커 넘기기가 바로 됨 (${el}초)"; else ng "도는 워커 넘기기가 ${el}초"; fi
check "새 워커를 띄울 때 앞 워커는 끝나 있음" done "$(awh "$AW" status hr1 --json | sed -n 's/.*"state":"\([a-z]*\)".*/\1/p')"
awh "$AW" handoff nope >/dev/null 2>&1; check "없는 워커는 코드 4" 4 "$?"
# 넘겨받은 워커가 지워지면(rm·clean·prune) 앞 워커에 흔적을 남기고, 앞 워커를 다시 넘길 수 있음 (그동안의 일부터 확인하게)
awh "$AW" run -n hg1 -d "$HR" -w feat/hg -- agy -p='기능 X' >/dev/null 2>&1; awh "$AW" wait hg1 --timeout 10 >/dev/null 2>&1
awh "$AW" handoff hg1 --to codex -n hg2 >/dev/null 2>&1; awh "$AW" wait hg2 --timeout 10 >/dev/null 2>&1
( cd "$HR/.aw-worktrees/hg1" && git add -A && git -c user.email=x@y -c user.name=x commit -qm 'hg2 가 한 일' )
awh "$AW" handoff hg2 --no-ask -n hg3 >/dev/null 2>&1; awh "$AW" wait hg3 --timeout 10 >/dev/null 2>&1
has "사슬 중간이 지워져도 끝 워커를 알려 줌" "$(awh "$AW" rm hg2 >/dev/null 2>&1; awh "$AW" handoff hg1 2>&1)" "지금 hg3 가 가지고 있습니다"
awh "$AW" rm hg3 >/dev/null 2>&1
if [ -d "$HR/.aw-worktrees/hg1" ]; then ng "마지막 주인을 지웠는데 worktree 가 남음"; else ok "마지막 주인을 지우면 worktree 를 지움 (브랜치는 남음)"; fi
has_all "지운 워커의 흔적을 앞 워커(또는 사슬의 처음)에 남김" "$(cat "$HH/workers/hg1/handoff.gone.hg2.md" "$HH/workers/hg1/handoff.gone.hg3.md" 2>&1)" "넘겨받았던 워커 hg2" "이 워커가 또 넘김: hg3" "넘겨받았던 워커 hg3" "브랜치 feat/hg 의 커밋은 남음"
: > "$HL"
out=$(awh "$AW" handoff hg1 --to codex -n hg4 2>&1); rc=$?; awh "$AW" wait hg4 --timeout 10 >/dev/null 2>&1
check "넘겨받은 쪽이 다 지워지면 앞 워커를 다시 넘김" 0 "$rc"
has_all "worktree 를 브랜치에서 다시 만들고 앞 워커에게는 묻지 않음" "$out" "다시 넘깁니다" "브랜치 feat/hg 에서 다시 만들었습니다" "넘긴 뒤의 일을 모름" "넘김: hg1 → hg4"
has_all "새 워커는 그동안의 일부터 확인하라는 지시와 흔적·그 뒤 커밋·처음 메모를 받음" "$(cat "$HL.stdin")" "기록이 지워져" "git log·git status·git diff 로 지금 상태를 먼저 확인" "## 다시 넘기는 것입니다" "hg2 가 한 일" "처음 넘길 때의 인계 메모"
check "앞 워커의 handed_to 는 새 워커로" hg4 "$(sed -n 's/^handed_to=//p' "$HH/workers/hg1/meta")"
awh "$AW" rm hg4 >/dev/null 2>&1; awh "$AW" rm hg1 >/dev/null 2>&1
awh "$AW" wait hc2 hr2 --timeout 10 >/dev/null 2>&1; awh "$AW" clean --all >/dev/null 2>&1

head_ "36. 새 버전 확인 (하루 한 번 뒤에서, 끄기)"
UH="$TMPROOT/uphome"; mkdir -p "$UH"; UA="$TMPROOT/aw-latest"
printf '#!/bin/sh\n# 공식 aw 흉내\nAW_VERSION=99.0.0\n' > "$UA"
awu() { env AW_HOME="$UH" AW_UPDATE_CHECK=1 AW_UPDATE_URL="file://$UA" XDG_CONFIG_HOME="$UH/cfg" "$@"; }
awu "$AW" list >/dev/null 2>&1
waitfor 25 grep -q '^latest=99.0.0' "$UH/update" && ok "뒤에서 받아 둠 (명령은 기다리지 않음)" || ng "새 버전을 받아 두지 못함: $(cat "$UH/update" 2>&1)"
has "더 새 버전이면 한 줄 알림 (오류 출력)" "$(awu "$AW" list 2>&1 >/dev/null)" "새 버전 99.0.0 이 있습니다"
hasnt "알림은 하루 한 번" "$(awu "$AW" list 2>&1 >/dev/null)" "새 버전"
sed -i.bak '/^notified=/d' "$UH/update" 2>/dev/null || { grep -v '^notified=' "$UH/update" > "$UH/u2"; mv "$UH/u2" "$UH/update"; }
hasnt "--json 에는 알리지 않음" "$(awu "$AW" list --json 2>&1 >/dev/null)" "새 버전"
has "aw version 이 알려 줌" "$(awu "$AW" version 2>&1)" "새 버전 99.0.0"
has "aw version --check 는 바로 물음" "$(awu "$AW" version --check 2>&1)" "새 버전 99.0.0 이 있습니다"
has "끄기" "$(awu "$AW" version --check off 2>&1)" "껐습니다"
rm -f "$UH/update"; awu "$AW" list >/dev/null 2>&1; sleep 1
if [ -f "$UH/update" ]; then ng "껐는데도 물음"; else ok "끄면 묻지 않음 (aw version --check off)"; fi
awu "$AW" version --check on >/dev/null 2>&1
env AW_HOME="$UH" AW_UPDATE_CHECK=0 AW_UPDATE_URL="file://$UA" XDG_CONFIG_HOME="$UH/cfg" "$AW" list >/dev/null 2>&1; sleep 1
if [ -f "$UH/update" ]; then ng "AW_UPDATE_CHECK=0 인데도 물음"; else ok "AW_UPDATE_CHECK=0 이면 묻지 않음"; fi
printf '#!/bin/sh\nAW_VERSION=0.1.0\n' > "$UA"
has "옛 판이면 최신이라고" "$(awu "$AW" version --check 2>&1)" "최신입니다"
# aw update: 새 판이면 공식 install.sh 를 받아 지금 aw 가 있는 곳(--prefix)으로 돌림. 최신이면 아무것도 안 함
UI="$TMPROOT/fake-install.sh"; printf '#!/bin/sh\nprintf "%%s\\n" "$*" > "%s"\n' "$TMPROOT/install.args" > "$UI"
awup() { env AW_HOME="$UH" AW_UPDATE_URL="file://$UA" AW_INSTALL_URL="file://$UI" AW_PREFIX="$TMPROOT/upbin" XDG_CONFIG_HOME="$UH/cfg" PATH=/usr/bin:/bin "$@"; }
has "최신이면 깔지 않음" "$(awup "$AW" update 2>&1)" "최신입니다"
if [ -f "$TMPROOT/install.args" ]; then ng "최신인데 설치 스크립트를 돌림"; else ok "최신이면 설치 스크립트를 안 돌림"; fi
printf '#!/bin/sh\nAW_VERSION=99.0.0\n' > "$UA"
has_all "새 판이어도 먼저 묻고, 터미널이 아니면 올리지 않음" "$(awup "$AW" update </dev/null 2>&1)" "→ 99.0.0" "aw update -y"
if [ -f "$TMPROOT/install.args" ]; then ng "묻지 않고 설치 스크립트를 돌림"; else ok "-y 없이는 바로 깔지 않음"; fi
has "-y 면 묻지 않고 바로 올림" "$(awup "$AW" update -y 2>&1)" "99.0.0 로 올립니다"
check "지금 aw 가 있는 곳으로 설치" "--prefix $TMPROOT/upbin" "$(cat "$TMPROOT/install.args" 2>/dev/null)"

head_ "37. Codex app-server (선택 실행, 같은 턴에 넣기, 중단과 재개)"
XB="$TMPROOT/app-bin"; XD="$TMPROOT/app-project"; XP="$TMPROOT/app-profiles"
mkdir -p "$XB" "$XD" "$XP/demo"
git -C "$XD" init -q
cat > "$XB/codex" <<'FAKE'
#!/bin/sh
printf '%s|%s\n' "$CODEX_HOME" "$*" > "$FAKE_APP_LOG/$AW_WORKER.launch"
if [ "$1" = exec ]; then
  printf '%s\n' '{"type":"thread.started","thread_id":"exec-id"}' \
    '{"type":"item.completed","item":{"type":"agent_message","text":"exec 답"}}' '{"type":"turn.completed"}'
  exit 0
fi
[ "$1" = app-server ] || exit 2
sid=app-$AW_WORKER; t=0; mode=''; exit_code=0; rejected=0
live="$AW_HOME/workers/$AW_WORKER/live"
case "$AW_WORKER" in
  live-denied) chmod a-w "$live" ;;
  live-full) rm "$live"; ln -s /dev/full "$live" ;;
esac
reply() { printf '{ "result":%s, "id":"%s" }\n' "$1" "$id"; }
notify() { printf '{"params":%s,"method":"%s"}\n' "$2" "$1"; }
turn() { notify "$1" '{"turn":{"items":[],"id":"turn-'"$t"'","status":"'"$2"'","error":'"$3"'},"threadId":"'"$sid"'"}'; }
pause_server() {
  : > "$FAKE_APP_LOG/$AW_WORKER.ready"
  i=0
  until [ -f "$FAKE_APP_LOG/$AW_WORKER.go" ]; do
    i=$((i + 1)); [ "$i" -lt 200 ] || exit 2
    sleep 0.1
  done
}
answer() {
  notify item/completed '{"item":{"text":"'"$1"'","type":"agentMessage","id":"fake-item"},"turnId":"turn-'"$t"'","threadId":"'"$sid"'"}'
  turn turn/completed completed null
}
while IFS= read -r line; do
  id=$(printf '%s\n' "$line" | sed -n 's/^{"id":"\([^"]*\)".*/\1/p')
  case "$line" in
    *'"method":"initialize"'*) reply '{}' ;;
    *'"method":"initialized"'*) ;;
    *'"method":"thread/start"'*)
      case "$line" in *'"model":"reject-model"'*) rejected=1; sid=app-rejected ;; esac
      if [ "$rejected" -eq 1 ] && { [ "$AW_WORKER" = app-pick-queued ] || [ "$AW_WORKER" = app-pick-exec ]; }; then
        pause_server
        printf '{"id":"%s","error":{"code":-32603,"message":"모델 오류","data":{"codexErrorInfo":"modelNotFound"}}}\n' "$id"
        continue
      fi
      reply '{"thread":{"id":"'"$sid"'"}}' ;;
    *'"method":"thread/resume"'*)
      sid=$(printf '%s\n' "$line" | sed -n 's/.*"threadId":"\([^"]*\)".*/\1/p')
      reply '{"thread":{"turns":[{"id":"이전 턴"}],"id":"'"$sid"'"}}' ;;
    *'"method":"thread/fork"'*) reply '{"thread":{"id":"'"$sid"'"}}' ;;
    *'"method":"turn/start"'*)
      t=$((t + 1))
      reply '{"turn":{"items":[],"id":"turn-'"$t"'"}}'
      turn turn/started inProgress null
      if [ "$rejected" -eq 1 ]; then
        turn turn/completed failed '{"codexErrorInfo":"modelNotFound","message":"모델 오류"}'
        continue
      fi
      case "$line" in
        *'"text":"HOLD-LOCK"'*) pause_server; answer '첫 턴의 답' ;;
        *'"text":"HOLD'*)
          mode=hold
          notify item/started '{"item":{"type":"reasoning","id":"r1"}}'
          notify item/reasoning/textDelta '{"itemId":"r1","delta":"숨긴 생각"}'
          notify item/agentMessage/delta '{"itemId":"m1","delta":"명령을 "}'
          notify item/agentMessage/delta '{"itemId":"m1","delta":"봅니다"}'
          notify item/completed '{"item":{"id":"m1","type":"agentMessage","text":"명령을 봅니다"}}'
          notify item/commandExecution/outputDelta '{"itemId":"inner-id","delta":"긴 출력"}'
          notify item/started '{"item":{"type":"commandExecution","command":"sleep 90","id":"inner-id"},"turnId":"turn-'"$t"'"}' ;;
        *'"text":"RACE"'*) mode=race ;;
        *'"text":"LIMIT"'*)
          notify account/rateLimits/updated '{"rateLimits":{"secondary":null,"primary":{"resetsAt":1900000000,"windowDurationMins":300,"usedPercent":100}}}'
          turn turn/completed failed '{"codexErrorInfo":"usageLimitExceeded","message":"계정이 이 요청을 거절했습니다"}' ;;
        *'"text":"STALE"'*)
          notify account/rateLimits/updated '{"rateLimits":{"primary":{"resetsAt":1900000000,"windowDurationMins":300,"usedPercent":100},"secondary":null}}'
          pause_server
          notify account/rateLimits/updated '{"rateLimits":{"primary":null,"secondary":null}}'
          turn turn/completed failed '{"codexErrorInfo":"badRequest","message":"시험 요청 오류"}' ;;
        *'"text":"FAIL"'*) turn turn/completed failed '{"codexErrorInfo":"badRequest","message":"시험 요청 오류"}' ;;
        *'"text":"BROKEN"'*) exit 0 ;;
        *'"text":"BAD-EOF"'*) answer '답은 왔음'; exit_code=7 ;;
        *'"text":"SWITCH"'*) answer '다음 턴에서 반영' ;;
        *'"text":"SUMMARY"'*)
          notify turn/completed '{"threadId":"'"$sid"'","turn":{"items":[{"type":"agentMessage","phase":"final_answer","text":"완료 알림의 답","id":"summary-id"}],"status":"completed","id":"turn-'"$t"'"}}' ;;
        *'"text":"STOP"'*)
          notify item/completed '{"item":{"type":"commandExecution","command":"sleep 90","id":"inner-id"}}'
          notify item/completed '{"item":{"type":"fileChange","changes":[{"path":"a.txt"}],"id":"file-id"}}'
          notify item/agentMessage/delta '{"itemId":"fake-item","delta":"중단 뒤 답\n"}'
          notify item/agentMessage/delta '{"itemId":"fake-item","delta":"둘째 "}'
          answer '중단 뒤 답\n둘째 줄에 \"따옴표\"' ;;
        *'"text":"RESUME"'*) answer '재개한 답' ;;
        *) answer 'app 답' ;;
      esac ;;
    *'"method":"turn/steer"'*)
      case "$mode" in
        race)
          turn turn/completed completed null
          printf '{"id":"%s","error":{"code":-32600,"message":"no active turn to steer"}}\n' "$id" ;;
        hold) reply '{"turnId":"turn-'"$t"'"}' ;;
      esac ;;
    *'"method":"turn/interrupt"'*)
      turn turn/completed interrupted null
      reply '{}' ;;
  esac
done
: > "$FAKE_APP_LOG/$AW_WORKER.eof"
exit "$exit_code"
FAKE
chmod +x "$XB/codex"
# 이전 파일 이동과 새 파일 게시 모두 멈춰서, aw say 가 잠금을 가진 채 기다리게 합니다.
APP_TEST_LN=$(command -v ln); APP_TEST_MV=$(command -v mv)
export APP_TEST_LN APP_TEST_MV
for tool in ln mv; do
  cat > "$XB/$tool" <<'FAKE_PUBLISH'
#!/bin/sh
case "${0##*/}" in ln) real=$APP_TEST_LN ;; mv) real=$APP_TEST_MV ;; esac
case "$1" in
  */app.message.*)
    if [ -n "${APP_TEST_PAUSE:-}" ]; then
      : > "$APP_TEST_PAUSE.ready"
      i=0
      until [ -f "$APP_TEST_PAUSE.go" ]; do
        i=$((i + 1)); [ "$i" -lt 200 ] || exit 2
        sleep 0.1
      done
    fi ;;
esac
exec "$real" "$@"
FAKE_PUBLISH
  chmod +x "$XB/$tool"
done
awx() {
  env PATH="$XB:$PATH" CODEX_PROFILE_ROOT="$XP" FAKE_APP_LOG="$XB" "$AW" "$@"
}
for name in live-ok live-denied live-full; do
  if [ "$name" = live-full ] && [ ! -c /dev/full ]; then skip 2 "/dev/full 이 없어 디스크가 찬 경우를 재현할 수 없음"; continue; fi
  if [ "$name" = live-denied ] && [ "$(id -u)" = 0 ]; then skip 2 "root 는 live 파일의 쓰기 제한을 받지 않음"; continue; fi
  awx run --app-server -n "$name" -d "$XD" -- codex exec --json test >/dev/null 2>&1
  fin "$name"
  [ "$name" != live-ok ] || continue
  xw="$AW_HOME/workers/$name"
  check "$name 기록 실패에도 경고 한 번, 정상 out과 결과, 성공 종료" \
    "1|0|app 답|$(cat "$AW_HOME/workers/live-ok/out")" \
    "$(grep -c 'live에 기록' "$xw/err")|$(cat "$xw/exit")|$(awx result "$name" --field text)|$(sed "s/$name/live-ok/g" "$xw/out")"
  check "$name 기록 실패 뒤에도 follow에 완성된 답 표시" \
    "$(printf 'app 답\n%s: done (종료 코드 0)' "$name")" "$(awx follow "$name" 2>&1)"
done
printf 'codex@demo --sandbox workspace-write\ncodex@demo -c model_reasoning_effort=high\n' > "$TMPROOT/app-defaults"
out=$(AW_DEFAULTS="$TMPROOT/app-defaults" awx run --app-server --profile demo -n app-hold -d "$XD" -- codex exec --json --model=model-a HOLD 2>&1)
xw="$AW_HOME/workers/app-hold"
waitfor 40 grep -q '"type":"command_execution"' "$xw/out"
has_each "직접 켜기, 계정과 기본 옵션, exec 명령 기록" \
  "$out" "Codex app-server 로 띄움" "$(cat "$XB/app-hold.launch")" "$XP/demo|app-server --listen stdio:// -c model_reasoning_effort=high" \
  "$(cat "$xw/inbox")" "\"cwd\":\"$XD\",\"model\":\"model-a\",\"sandbox\":\"workspace-write\"" "$(cat "$xw/cmd.orig")" "--model=model-a"
has_all "도는 중 상태와 세션, 명령 표시" "$(awx list --json --state running)$(awx peek app-hold)" \
  '"name":"app-hold","state":"running"' '"session":"app-app-hold"' 'sleep 90'
awx wait app-hold --idle 1 --timeout 8 >/dev/null 2>&1
check "출력이 조용하면 aw wait --idle 은 코드 3" 3 "$?"
out=$(awx say app-hold --now -- "$(printf '둘째 "말" %s\n다음 줄' '\')" 2>&1)
until_has 30 '그중 전달 1개' awx status app-hold
has_each "도는 턴 ID 로 steer 를 보내고 응답 후 1번으로 셈" "$out" "도는 턴에" "$uh" "넣은 메시지 1개, 그중 전달 1개" \
  "$(cat "$xw/inbox")" '"method":"turn/steer","params":{"threadId":"app-app-hold","expectedTurnId":"turn-1"' \
  "$(cat "$xw/inbox")" '둘째 \"말\" \\\n다음 줄'
check "steer 가 도는 동안 새 턴을 시작하지 않음" 1 "$(grep -c '"method":"turn/start"' "$xw/inbox")"
awx say app-hold --interrupt -- STOP >/dev/null 2>&1
fin app-hold
out=$(awx wait app-hold --timeout 5 2>&1); rc=$?
has_each "턴을 끊고 새 턴에서 답, 전달 수와 표준 입력 닫기" "$out" "종료 코드 0" "rc=$rc" "rc=0" \
  "$(cat "$xw/inbox")" '"method":"turn/interrupt","params":{"threadId":"app-app-hold","turnId":"turn-1"}' \
  "$(awx result app-hold --field text)" "$(printf '중단 뒤 답\n둘째 줄에 "따옴표"')" \
  "$(awx status app-hold)" '넣은 메시지 2개, 그중 전달 2개' "$([ -f "$XB/app-hold.eof" ] && printf EOF)" EOF
has "끝난 워커는 aw say 거절" "$(awx say app-hold -- 늦음 2>&1)" "이미 끝났습니다"
has_all "app-server는 live에 답 조각을 남기고 생각 내용과 명령 출력 조각은 버림" "$(cat "$xw/live")" \
  '"type":"item.delta"' '"delta":"명령을 "' '!숨긴 생각' '!긴 출력'
has_all "out과 logs에는 이전 형식의 완성 사건만 남음" "$(awx logs app-hold)" \
  '"text":"명령을 봅니다"' '"type":"command_execution"' '!"item.delta"' '!"reasoning"'
check "live에서 조각과 생각 시작을 빼면 out과 같은 순서와 내용" "$(cat "$xw/out")" \
  "$(grep -Ev '"type":"(item\.delta|reasoning)"' "$xw/live")"
check "follow는 app-server의 생각, 명령과 파일을 표시하고 조각에서 빠진 뒷부분만 이어 씀" \
  "$(printf '생각 중\n명령을 봅니다\n$ sleep 90\n명령 끝 sleep 90\n파일 a.txt\n중단 뒤 답\n둘째 줄에 "따옴표"\napp-hold: done (종료 코드 0)')" \
  "$(awx follow app-hold)"
check "app-server의 peek은 조각을 세지 않음" 1 "$(awx peek app-hold | grep -c '명령을 봅니다')"

awx resume app-hold -- RESUME >/dev/null 2>&1
awx resume app-hold --fork -- RESUME >/dev/null 2>&1
awx resume app-hold --no-app-server -n app-exec-resume -- RESUME >/dev/null 2>&1
fin app-hold-r1 app-hold-f1 app-exec-resume
has_each "재개와 갈래는 app-server, 명시적으로 끄면 exec resume" \
  "$(cat "$AW_HOME/workers/app-hold-r1/inbox")" '"method":"thread/resume"' \
  "$(cat "$AW_HOME/workers/app-hold-r1/inbox")" '"threadId":"app-app-hold"' \
  "$(cat "$XB/app-hold-r1.launch")" "$XP/demo|app-server" "$(awx result app-hold-r1 --field text)" '재개한 답' \
  "$(cat "$AW_HOME/workers/app-hold-f1/inbox")" '"method":"thread/fork"' \
  "$(awx status app-hold-f1 --json)" '"session":"app-app-hold-f1"' "$(cat "$XB/app-exec-resume.launch")" 'resume app-app-hold'

awx run -n app-default -d "$XD" -- codex exec --json test >/dev/null 2>&1
(AW_APP_SERVER=1 awx run -n app-env -d "$XD" -- codex exec --json test) >/dev/null 2>&1
(AW_APP_SERVER=1 awx run --no-app-server -n app-off -d "$XD" -- codex exec --json test) >/dev/null 2>&1
x_exp=$(awx run --app-server -n app-unsupported -d "$XD" -- codex exec --json --output-last-message dummy test 2>&1)
x_env=$(AW_APP_SERVER=1 awx run -n app-quiet -d "$XD" -- codex exec --json --output-last-message dummy test 2>&1)
fin app-default app-env app-off app-unsupported app-quiet
check "follow는 codex exec에서 완성된 말만 한 번에 표시" "$(printf 'exec 답\napp-default: done (종료 코드 0)')" "$(awx follow app-default)"
has_each "기본과 끄기는 exec, 환경변수는 켜기, 지원하지 않는 옵션 안내는 명시했을 때만" \
  "$(cat "$XB/app-default.launch")" '|exec --json' "$(cat "$XB/app-env.launch")" "$CODEX_HOME|app-server" \
  "$(cat "$XB/app-off.launch")" '|exec --json' "$(cat "$XB/app-unsupported.launch")" '|exec --json --output-last-message' \
  "$x_exp" '--app-server: 옮기지 못하는 옵션 또는 인자: --output-last-message' \
  "$(cat "$XB/app-quiet.launch")" '|exec --json --output-last-message' "$x_env" '!--app-server:'

printf 'codex Codex.\n  reject-model@high Model.\n' > "$TMPROOT/app-pick"
(AW_PICK="$TMPROOT/app-pick" awx pick --app-server -n app-pick -d "$XD" -- SUMMARY) >/dev/null 2>&1
fin app-pick
xd="$AW_HOME/workers/app-pick"
has_each "aw pick 폴백도 app-server, 성공한 세션과 끝난 턴의 답을 기록" \
  "$(cat "$xd/err.model")" 'modelNotFound' "$(cat "$xd/cmd.orig")" '!reject-model' \
  "$(awx status app-pick --json)" '"session":"app-app-pick"' \
  "$(awx result app-pick --field text)" '완료 알림의 답' "$(cat "$xd/meta")" 'pick_fallback=1'

(AW_PICK="$TMPROOT/app-pick" awx pick --app-server -n app-pick-queued -d "$XD" -- SUMMARY) >/dev/null 2>&1
xd="$AW_HOME/workers/app-pick-queued"
waitfor 40 test -f "$XB/app-pick-queued.ready"
out=$(awx say app-pick-queued -- KEEP-QUEUED 2>&1); rc=$?
APP_TEST_PAUSE="$XB/pick-publish" awx say app-pick-queued -- KEEP-DURING-RETRY > "$XB/pick-say.out" 2>&1 &
say_job=$!
waitfor 40 test -f "$XB/pick-publish.ready"
: > "$XB/app-pick-queued.go"
waitfor 40 grep -qs modelNotFound "$xd/err"
early=kept
if waitfor 8 test -f "$xd/err.model"; then early=rotated; fi
: > "$XB/pick-publish.go"
wait "$say_job"; paused_rc=$?
fin app-pick-queued
has_each "모델이 거절돼도 접수한 메시지와 잠금 안의 메시지를 폴백에서 각각 한 번 전달" \
  "$out" '넣은 메시지 1개, 그중 전달 0개' "접수=$rc/$paused_rc" '접수=0/0' "폴백 전 기록=$early" '폴백 전 기록=kept' \
  "$(cat "$xd/err.model" 2>/dev/null)" 'modelNotFound' "$(awx status app-pick-queued)" '넣은 메시지 2개, 그중 전달 2개' \
  "전송=$(grep -c 'KEEP-QUEUED' "$xd/inbox")/$(grep -c 'KEEP-DURING-RETRY' "$xd/inbox")" '전송=1/1'

# 모델 옵션을 뺀 재시도에만 기본 옵션 묶음이 붙습니다. 이 묶음은 app-server 로 옮길 수 없습니다.
printf 'codex --model default-model --output-last-message unused\n' > "$TMPROOT/app-exec-defaults"
(AW_DEFAULTS="$TMPROOT/app-exec-defaults" AW_PICK="$TMPROOT/app-pick" awx pick --app-server -n app-pick-exec -d "$XD" -- SUMMARY) >/dev/null 2>&1
xd="$AW_HOME/workers/app-pick-exec"
waitfor 40 test -f "$XB/app-pick-exec.ready"
awx say app-pick-exec -- KEEP-ON-FAIL > "$XB/pick-exec.say" 2>&1
: > "$XB/app-pick-exec.go"
fin app-pick-exec
has_each "exec 로만 재시도할 수 있으면 대기 메시지를 보존하고 실패로 알림" \
  "$(cat "$XB/pick-exec.say")" '넣었습니다' "$(cat "$xd/app.queue/1")" 'KEEP-ON-FAIL' \
  "$(awx status app-pick-exec)" '넣은 메시지 1개, 그중 전달 0개' "$(awx status app-pick-exec --json)" '"state":"failed"' \
  "$(awx errs app-pick-exec)" '전달하지 못한 메시지가 남아'

awx run --app-server -n app-lock-live -d "$XD" -- codex exec --json HOLD-LOCK >/dev/null 2>&1
xd="$AW_HOME/workers/app-lock-live"
waitfor 40 test -f "$XB/app-lock-live.ready"
APP_TEST_PAUSE="$XB/lock-publish" awx say app-lock-live -- KEEP-LOCKED > "$XB/lock-say.out" 2>&1 &
say_job=$!
waitfor 40 test -f "$XB/lock-publish.ready"
# 실제로 30초 기다리는 대신 잠금의 수정 시각만 앞당깁니다.
touch -h -t 200001010000 "$xd/inbox.lock"
: > "$XB/app-lock-live.go"
waitfor 40 grep -q 'completed' "$xd/app.events"
early=open
if waitfor 8 test -f "$xd/inbox.closed"; then early=closed; fi
: > "$XB/lock-publish.go"
wait "$say_job"; paused_rc=$?
fin app-lock-live
has_each "살아 있는 잠금 주인은 30초가 지나도 입력을 지킬 수 있음" \
  "입력=$early" '입력=open' "접수=$paused_rc" '접수=0' "$(cat "$XB/lock-say.out")" '넣었습니다' \
  "$(awx status app-lock-live)" '넣은 메시지 1개, 그중 전달 1개' "$(cat "$xd/inbox")" 'KEEP-LOCKED'

awx run --app-server -n app-lock-dead -d "$XD" -- codex exec --json HOLD >/dev/null 2>&1
xd="$AW_HOME/workers/app-lock-dead"
waitfor 40 grep -q '"type":"command_execution"' "$xd/out"
sh -c 'ln -s "$$:exited" "$1"' sh "$xd/inbox.lock"
waitfor 30 test ! -L "$xd/inbox.lock"; dead_rc=$?
ln -s "$$:old-start" "$xd/inbox.lock"
waitfor 30 test ! -L "$xd/inbox.lock"; reused_rc=$?
awx say app-lock-dead --interrupt -- STOP >/dev/null 2>&1; stop_rc=$?
if [ "$stop_rc" -eq 0 ]; then fin app-lock-dead; else awx stop app-lock-dead >/dev/null 2>&1; fi
check "종료한 주인과 다른 프로세스에 재사용된 PID 의 잠금은 회수" '0/0/0' "$dead_rc/$reused_rc/$stop_rc"

awx run --app-server -n app-race -d "$XD" -- codex exec --json RACE >/dev/null 2>&1
waitfor 30 grep -q '"type":"turn.started"' "$AW_HOME/workers/app-race/out"
awx say app-race -- SWITCH >/dev/null 2>&1
fin app-race
has_each "steer 직전에 턴이 끝나면 한 번만 다음 턴으로 보내고 전달로 셈" \
  "$(awx result app-race --field text)" '다음 턴에서 반영' "$(awx status app-race)" '넣은 메시지 1개, 그중 전달 1개' \
  "starts=$(grep -c '"method":"turn/start"' "$AW_HOME/workers/app-race/inbox")" 'starts=2'

for x in LIMIT FAIL BROKEN BAD-EOF; do
  awx run --app-server -n "app-$x" -d "$XD" -- codex exec --json "$x" >/dev/null 2>&1
done
fin app-LIMIT app-FAIL app-BROKEN app-BAD-EOF
awx wait app-LIMIT app-FAIL app-BROKEN app-BAD-EOF --timeout 5 >/dev/null 2>&1
check "턴 실패, 예고 없는 종료, 서버 오류 코드는 모두 aw wait 실패" "1 1 1 1 1" \
  "$? $(cat "$AW_HOME/workers/app-LIMIT/exit") $(cat "$AW_HOME/workers/app-FAIL/exit") $(cat "$AW_HOME/workers/app-BROKEN/exit") $(cat "$AW_HOME/workers/app-BAD-EOF/exit")"
has_each "실패 상태와 한도 사유, 초기화 시각, 오류 메시지" \
  "$(awx status app-LIMIT --json)" '"limit":true,"reason":"limit","resets_at":1900000000' \
  "$(awx status app-FAIL --json)" '"limit":false,"reason":"exit","resets_at":null' \
  "$(awx errs app-FAIL)" '시험 요청 오류' "$(awx errs app-BAD-EOF)" '종료 코드 7'

xh="$TMPROOT/app-codex-home"
mkdir -p "$xh/sessions"
printf '%s\n' '{"payload":{"rate_limits":{"primary":{"used_percent":100,"window_minutes":300,"resets_at":1900000000}}}}' \
  > "$xh/sessions/rollout-app-app-STALE.jsonl"
(CODEX_HOME="$xh" awx run --app-server -n app-STALE -d "$XD" -- codex exec --json STALE) >/dev/null 2>&1
xd="$AW_HOME/workers/app-STALE"
waitfor 40 grep -qs '1900000000' "$xd/app.rates"; rate_rc=$?
: > "$XB/app-STALE.go"
fin app-STALE
has_each "빈 한도 알림은 이전 100% 기록과 세션 파일의 한도를 지움" \
  "이전 한도=$rate_rc" '이전 한도=0' "$([ -f "$xd/app.rates" ] && [ ! -s "$xd/app.rates" ] && printf '빈 파일')" '빈 파일' \
  "$(awx status app-STALE --json)" '"limit":false,"reason":"exit","resets_at":null' "$(awx errs app-STALE)" '시험 요청 오류'

awx run --app-server -n app-handoff -d "$XD" -- codex exec --json HOLD >/dev/null 2>&1
waitfor 40 grep -q '"type":"command_execution"' "$AW_HOME/workers/app-handoff/out"
out=$(awx handoff app-handoff --app-server --to codex -n app-takeover --wait 10 2>&1)
fin app-handoff app-takeover
has_each "app-server 워커에서 인계 메모를 받아 새 app-server 워커에 stdin 으로 전달" \
  "$out" 'aw say --interrupt' "$out" '넘김: app-handoff → app-takeover' \
  "$(cat "$AW_HOME/workers/app-takeover/inbox")" "앞 워커의 인계 메모" "$(awx result app-takeover --field text)" 'app 답' \
  "$(awx status app-takeover --json)" '"handed_from":"app-handoff"'

head_ "38. aw follow, 최근 활동부터 종료까지 이어 보기"
FH="$TMPROOT/follow"
mkdir -p "$FH"
cat > "$FH/claude" <<'FAKE'
#!/bin/sh
case " $* " in
  *" --output-format json "*) printf '%s\n' '{"type": "result",' '"result": "마지막 답\n둘째 줄"}'; exit 0 ;;
esac
printf '%s\n' '{"type":"system","subtype":"init","session_id":"FL1"}' \
  '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"오래된 말"}]}}' \
  '{"type":"system","subtype":"thinking_tokens","estimated_tokens":42}' \
  '{"type":"system","subtype":"thinking_tokens","estimated_tokens":84}' \
  '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"첫 줄\n\"둘째\""}]}}'
i=0
while [ ! -f "$F_DIR/go" ]; do
  i=$((i+1)); [ "$i" -lt 100 ] || exit 2
  sleep 0.1
done
printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Read","input":{"file_path":"a.txt"}}]}}' \
  '{"type":"result","result":"첫 줄\n\"둘째\"","num_turns":1,"session_id":"FL1"}'
FAKE
chmod +x "$FH/claude"
awf() { env PATH="$FH:$PATH" F_DIR="$FH" "$AW" "$@"; }
awf run -d "$FH" -n fl-c --no-say -- claude --print --output-format=stream-json --verbose '첫 줄
--output-format=json
끝' >/dev/null 2>&1
fw="$AW_HOME/workers/fl-c"
waitfor 25 grep -q 둘째 "$fw/out"
"$AW" follow fl-c -n 2 > "$FH/view" &
fv=$!
waitfor 25 grep -q 둘째 "$FH/view"
check "여러 줄 프롬프트 속 형식 옵션은 무시하고 완료된 말과 생각 시작을 한 번만 표시" \
  "$(printf '생각 중\n첫 줄\n"둘째"')" "$(cat "$FH/view")"

# 첫 읽기에서 멈춘 동안 워커가 새 출력을 남기게 해 지난 활동과 새 활동의 경계를 검사합니다.
mkdir "$FH/tap"
cat > "$FH/tap/head" <<'FAKE'
#!/bin/sh
if [ "$1" = -c ] && [ "$3" -ef "$F_OUT" ]; then
  : > "$F_DIR/reading"
  i=0
  while [ ! -f "$F_DIR/continue" ]; do
    i=$((i+1)); [ "$i" -lt 100 ] || exit 2
    sleep 0.1
  done
fi
exec "$F_HEAD" "$@"
FAKE
chmod +x "$FH/tap/head"
env PATH="$FH/tap:$PATH" F_DIR="$FH" F_HEAD="$(command -v head)" F_OUT="$fw/out" "$AW" follow fl-c -n 0 > "$FH/new" &
fn=$!
waitfor 25 test -f "$FH/reading"
: > "$FH/go"
fin fl-c
: > "$FH/continue"
if waitfor 25 gone "$fv" "$fn"; then wait "$fv" "$fn"; check "워커가 끝나면 follow도 성공으로 끝남" 0 "$?"
else kill "$fv" "$fn" 2>/dev/null; ng "워커가 끝나도 follow가 남음"; fi
check "-n 0은 지난 활동을 읽는 동안 붙은 새 활동도 표시" "$(printf '도구 Read a.txt\nfl-c: done (종료 코드 0)')" "$(cat "$FH/new")"
check "claude 완성된 말은 한 번만, 끝에 도구와 종료 상태" \
  "$(printf '생각 중\n첫 줄\n"둘째"\n도구 Read a.txt\nfl-c: done (종료 코드 0)')" "$(cat "$FH/view")"
has_each "claude 결과, 진행, 세션과 상태 유지" \
  "$("$AW" result fl-c --field result)" "$(printf '첫 줄\n"둘째"')" "$("$AW" peek fl-c)" "Read     a.txt" \
  "$("$AW" status fl-c --json)" '"session":"FL1"' "$("$AW" list --json --name fl-c)" '"state":"done"'
awf handoff fl-c --no-ask --to claude -n fl-h >/dev/null 2>&1
awf run -n fl-j -- claude -p --output-format json 작업 >/dev/null 2>&1
"$AW" run -n fl-t -- sh -c 'printf "옛 줄\n줄 1\n마지막"; exit 7' >/dev/null 2>&1
fj='{"type":"stream_event","text":"정상"}'
"$AW" run -n fl-raw -- printf '%s\n' "$fj" >/dev/null 2>&1
fin fl-j fl-t fl-h fl-raw
has_all "일반 실행과 handoff 모두 claude 조각 옵션을 자동으로 붙이지 않음" \
  "$(cat "$fw/cmd" "$AW_HOME/workers/fl-h/cmd")" "--print" "-p" "!--include-partial-messages"
check "일반 명령의 JSON은 follow와 result에 그대로" "$(printf '%s\nfl-raw: done (종료 코드 0)|정상' "$fj")" \
  "$("$AW" follow fl-raw)|$("$AW" result fl-raw --field text)"
has_all "실시간 정보가 없는 json은 안내와 답만" "$("$AW" follow fl-j)" \
  "실시간 출력이 없습니다" "$(printf '마지막 답\n둘째 줄')" '!"result"' 'done (종료 코드 0)'

# json 워커가 끝나자마자 폴더가 사라지면 pid나 exit만 기다리지 않습니다.
fg="$AW_HOME/workers/fl-gone"
mkdir "$fg"; cp "$AW_HOME/workers/fl-j/args" "$AW_HOME/workers/fl-j/cmd" "$AW_HOME/workers/fl-j/meta" "$fg/"
printf '%s\n' "$$" > "$fg/pid"
"$AW" follow fl-gone > "$FH/gone" 2>&1 &
fv=$!
waitfor 25 grep -q '실시간 출력' "$FH/gone"
mv "$fg" "$FH/removed"
if waitfor 20 gone "$fv"; then
  wait "$fv"; rc=$?
  has_all "json 워커의 기록이 지워지면 알리고 종료" "$(cat "$FH/gone") rc=$rc" '기록이 지워졌습니다' 'rc=4'
else kill "$fv" 2>/dev/null; ng "json 워커의 기록을 지워도 follow가 남음"; fi

# 명령 PID가 사라져도 run.sh가 종료 코드를 쓰기 전까지 살아 있습니다.
fd="$AW_HOME/workers/fl-delay"
mkdir "$fd"; printf 'name=fl-delay\n' > "$fd/meta"; printf 'codex\n' > "$fd/cmd"
printf '%s\n' '{"type":"item.delta","item":{"id":"a","type":"agent_message","delta":"끝"}}' > "$fd/live"
sh -c 'echo "$$" > "$1/pgid"; sleep 2; printf "%s" "$2" >> "$1/live"; echo 0 > "$1/exit"' sh "$fd" \
  '{"type":"item.completed","item":{"id":"a","type":"agent_message","text":"끝까지"}}' &
fp=$!
waitfor 10 test -s "$fd/pgid"
"$AW" follow fl-delay > "$FH/delay" &
fv=$!
waitfor 7 grep -q 끝 "$FH/delay"
check "종료 처리 중에도 먼저 받은 조각을 표시" "끝" "$(cat "$FH/delay")"
wait "$fp"
if waitfor 20 gone "$fv"; then
  wait "$fv"
  check "종료 정리가 길어도 마지막 말과 성공 상태를 확인" "$(printf '끝까지\nfl-delay: done (종료 코드 0)')" "$(cat "$FH/delay")"
else kill "$fv" 2>/dev/null; ng "종료 정리 후에도 follow가 남음"; fi
check "줄바꿈 없이 끝난 마지막 사건도 -n 0에서는 지난 활동" \
  "fl-delay: done (종료 코드 0)" "$("$AW" follow fl-delay -n 0)"
out=$("$AW" follow fl-t -n 2); rc=$?
check "일반 명령은 최근 두 줄 그대로, 실패하면 wait과 같은 코드" \
  "$(printf '줄 1\n마지막\nfl-t: failed (종료 코드 7)')|1" "$out|$rc"
check "이미 끝난 워커에 -n 0이면 종료 상태만" "fl-c: done (종료 코드 0)" "$("$AW" follow -n 0 fl-c)"
"$AW" follow no-such >/dev/null 2>&1; rc1=$?
"$AW" follow fl-c fl-j >/dev/null 2>&1; rc2=$?
"$AW" follow fl-c -n -1 >/dev/null 2>&1; rc3=$?
check "없는 이름, 여러 이름, 잘못된 줄 수를 거절" '4 1 1' "$rc1 $rc2 $rc3"

head_ "39. follow 기록 복구와 종료 처리"
follow_fixture() {
  fd="$AW_HOME/workers/$1"
  mkdir "$fd"
  printf 'name=%s\n' "$1" > "$fd/meta"
  printf '%s\n' "$2" > "$fd/cmd"
  printf '%s\n' "$$" > "$fd/pid"
  if [ "$3" = done ]; then echo 0 > "$fd/exit"; fi
}
follow_ended() {
  if ! waitfor 25 gone "$fv"; then
    kill "$fv" 2>/dev/null
    ng "$1 follow가 남음"
  fi
  wait "$fv"; rc=$?
}

follow_fixture fl-space codex done
printf '%s\n' '{"type": "item.completed", "item": {"id": "t1", "type": "reasoning", "text": "HIDDEN"}}' \
  '{"type": "item.completed", "item": {"id": "t2", "type": "agent_message", "text": "공백 포함"}}' > "$fd/out"
check "공백이 있는 codex 사건에서 생각 내용은 숨기고 말은 표시" \
  "$(printf '생각 중\n공백 포함\nfl-space: done (종료 코드 0)')" "$("$AW" follow fl-space)"
for agent in codex claude agy devin kiro-cli; do
  follow_fixture "fl-unknown-$agent" "$agent" done
  echo '{"type": "new_event", "text": "HIDDEN"}' > "$fd/out"
  check "$agent 낯선 사건은 원문을 내지 않음" "fl-unknown-$agent: done (종료 코드 0)" "$("$AW" follow "fl-unknown-$agent")"
done
follow_fixture fl-block claude done
printf "%s\n" "'claude' '-p' '--output-format' 'stream-json' '--verbose' '--' '--output-format=json'" > "$fd/args"
printf '%s\n' '{"type": "assistant", "message": {"role": "assistant", "content": [{"type": "thinking", "thinking": "HIDDEN"}, {"text": "ONE", "type": "text"}, {"text": "TWO", "type": "text"}, {"type": "tool_use", "name": "Read", "input": {"blocks": [{"type": "text", "text": "HIDDEN"}]}}]}}' \
  '{"type": "result", "result": "마친 답"}' > "$fd/out"
check "claude는 -- 뒤 옵션을 무시하고 각 말 블록과 최종 답을 표시하며 생각과 중첩 입력은 숨김" \
  "$(printf '생각 중\nONE\nTWO\n도구 Read\n마친 답\nfl-block: done (종료 코드 0)')" "$("$AW" follow fl-block)"

for agent in kiro-cli agy claude; do
  follow_fixture "fl-final-$agent" "$agent" done
  case "$agent" in
    kiro-cli) printf '%s\n' '{"type":"sessionUpdate","data":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"앞"}}}}' \
        '{"type":"runFinished","data":{"finalText":"앞뒤"}}' ;;
    agy) printf '%s\n' '{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"앞"}}' \
        '{"response":"앞뒤"}' ;;
    claude) printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"앞"}]}}' \
        '{"type":"result","result":"앞뒤"}' ;;
  esac > "$fd/out"
  check "$agent 최종 답에서 조각에 없던 뒷부분만 이어 씀" \
    "$(printf '앞뒤\nfl-final-%s: done (종료 코드 0)' "$agent")" "$("$AW" follow "fl-final-$agent")"
done

follow_fixture fl-repair codex done
echo '{"type":"item.completed","item":{"id":"a","type":"agent_message","text":"PART DONE"}}' > "$fd/out"
for problem in empty partial denied; do
  : > "$fd/live"
  case "$problem" in
    partial) echo '{"type":"item.delta","item":{"id":"a","type":"agent_message","delta":"PART"}}' > "$fd/live" ;;
    denied) chmod a-r "$fd/live" ;;
  esac
  check "$problem live 기록은 out으로 보완하고 표준 오류 없이 한 번만 표시" \
    "$(printf 'PART DONE\nfl-repair: done (종료 코드 0)')" "$("$AW" follow fl-repair 2>&1)"
done

for format in json stream; do
  if [ "$format" = json ]; then
    follow_fixture fl-past-json claude running
    printf "%s\n" "'claude' '-p' '--output-format' 'json'" > "$fd/args"
    printf '%s' '{"type":"result","result":"PAST"}' > "$fd/out"
  else
    follow_fixture fl-past-stream codex running
    printf '%s' '{"type":"item.completed","item":{"id":"a","type":"agent_message","text":"PAST"}}' > "$fd/out"
  fi
  rm -f "$FH/reading" "$FH/continue"
  env PATH="$FH/tap:$PATH" F_DIR="$FH" F_HEAD="$(command -v head)" F_OUT="$fd/out" \
    "$AW" follow "fl-past-$format" -n 0 > "$FH/past" 2>&1 &
  fv=$!
  if [ "$format" = json ]; then waitfor 15 grep -q '실시간 출력' "$FH/past"
  else waitfor 15 test -f "$FH/reading"; fi
  echo 0 > "$fd/exit"
  : > "$FH/continue"
  follow_ended "$format"
  has_all "$format -n 0은 줄바꿈 없는 과거 답 뒤에 종료 기록만 생기면 답을 생략" \
    "$(cat "$FH/past") rc=$rc" 'done (종료 코드 0)' 'rc=0' '!PAST'
done

follow_fixture fl-reuse codex running
echo '{"type":"item.delta","item":{"id":"a","type":"agent_message","delta":"OLD"}}' > "$fd/live"
"$AW" follow fl-reuse > "$FH/reuse" 2>&1 &
fv=$!
waitfor 15 grep -q OLD "$FH/reuse"
mv "$fd" "$FH/old-record"
follow_fixture fl-reuse codex done
echo '{"type":"item.completed","item":{"id":"a","type":"agent_message","text":"NEW"}}' > "$fd/out"
follow_ended fl-reuse
has_all "같은 이름의 새 워커가 끝나도 기존 follow는 기록 삭제로 종료" \
  "$(cat "$FH/reuse") rc=$rc" OLD '기록이 지워졌습니다' 'rc=4' '!NEW' '!done'

follow_fixture fl-retry codex running
cp "$FH/old-record/live" "$fd/live"
"$AW" follow fl-retry > "$FH/retry" 2>&1 &
fv=$!
waitfor 15 grep -q OLD "$FH/retry"
echo '{"type":"item.completed","item":{"id":"a","type":"agent_message","text":"OLD NEW"}}' > "$FH/next"
mv "$FH/next" "$fd/live"; : > "$fd/out.model"; echo 0 > "$fd/exit"
follow_ended fl-retry
check "재시도에서 같은 id를 써도 지난 조각을 빼지 않음" \
  "$(printf 'OLD\nOLD NEW\nfl-retry: done (종료 코드 0)')" "$(cat "$FH/retry")"

follow_fixture fl-signal codex running
cp "$FH/old-record/live" "$fd/live"
for sig in TERM HUP; do
  "$AW" follow fl-signal > "$FH/signal-$sig" 2>&1 &
  fv=$!
  waitfor 15 grep -q OLD "$FH/signal-$sig"
  children=$(kids_of "$fv")
  kill -"$sig" "$fv"
  follow_ended "$sig"
  if [ -n "$children" ] && waitfor 10 gone $children; then ok "$sig 부모에게만 보내도 하위 프로세스를 거둠"
  else ng "$sig 하위 프로세스 정리"; fi
done
echo 0 > "$fd/exit"

if command -v perl >/dev/null 2>&1; then
  follow_fixture fl-zombie codex running
  rm "$fd/pid"
  perl -e 'my $pid = fork; die unless defined $pid; exit 0 unless $pid;
    open(my $f, ">", "$ARGV[0]/pgid") or die; print $f "$pid\n"; close $f;
    for (1..100) { last if -f "$ARGV[0]/reap"; select undef, undef, undef, 0.1; } wait' "$fd" &
  fp=$!
  waitfor 15 test -s "$fd/pgid"
  "$AW" follow fl-zombie > "$FH/zombie" 2>&1 &
  fv=$!
  follow_ended fl-zombie
  : > "$fd/reap"; wait "$fp"
  check "회수되지 않은 run.sh는 종료 기록을 계속 기다리지 않음" \
    'fl-zombie: lost (종료 코드 없음)|1' "$(cat "$FH/zombie")|$rc"
else skip 1 "perl 이 없어 회수되지 않은 프로세스를 재현할 수 없음"
fi

head_ "40. aw wait --follow, 기다리면서 진행 보기"
has_all "wait 도움말이 진행 보기와 없는 워커의 종료 코드를 안내" "$("$AW" wait --help)" "--follow" "-n" "4 워커 없음"
has "follow 도움말이 기다리면서 보여 주는 방법을 안내" "$("$AW" help follow)" "aw wait <이름> --follow"
check "평소 wait 은 여러 워커의 요약만 한 번씩 출력" \
  "$(printf 'fl-c: done (종료 코드 0)\nfl-t: failed (종료 코드 7)')" "$("$AW" wait fl-c fl-t 2>&1)"
follow_fixture -n sh done
check "평소 wait 은 -n 이라는 이름도 그대로 기다림" "-n: done (종료 코드 0)" "$("$AW" wait -n)"
out=$("$AW" wait fl-c fl-t --follow 2>&1); rc=$?
has_all "--follow 는 이름 둘을 거절" "$out rc=$rc" "하나만" "rc=1" "!종료 코드"
for opt in '' --follow; do
  out=$("$AW" wait "fl-c fl-raw" $opt 2>&1); rc=$?
  has_all "wait${opt:+ $opt} 에서 공백이 든 이름 하나를 두 워커로 해석하지 않음" "$out rc=$rc" "잘못" "rc=1" "!종료 코드"
done
"$AW" wait no-such --follow >/dev/null 2>&1; rc1=$?
"$AW" wait fl-c --follow -n -1 >/dev/null 2>&1; rc2=$?
check "wait --follow 에서 없는 워커와 잘못된 줄 수" "4 1" "$rc1 $rc2"
check "wait --follow 가 생각 내용을 숨기고 follow 와 같은 활동을 출력" \
  "$("$AW" follow fl-space)" "$("$AW" wait --follow fl-space)"
check "wait --follow -n 0 은 지난 활동을 생략" "fl-c: done (종료 코드 0)" "$("$AW" wait -n 0 fl-c --follow)"
out=$("$AW" wait fl-t --follow -n 2 2>&1); rc=$?
check "일반 명령의 마지막 조각 뒤 새 줄에 실패 요약을 한 번 출력" \
  "$(printf '줄 1\n마지막\nfl-t: failed (종료 코드 7)|1')" "$out|$rc"
follow_fixture wf-fail claude done
printf 'auth=token\nacp_result=error\n' >> "$fd/meta"
echo 1 > "$fd/exit"; echo 'invalid bearer token, rate limit exceeded' > "$fd/err"; : > "$fd/out"
out=$("$AW" wait wf-fail --follow 2>&1); rc=$?
check "실패 사유, 한도와 토큰 알림을 wait 과 똑같이 한 번만 출력" "$("$AW" wait wf-fail 2>&1)|1" "$out|$rc"

# 별도 프로세스를 워커로 둬서 시험 셸의 자식들이 새 명령으로 잡히지 않게 합니다.
sleep 60 &
wf_worker=$!
follow_fixture wf-live codex running
echo "$wf_worker" > "$fd/pid"; : > "$fd/out"
wf_delta() { printf '{"type":"item.delta","item":{"id":"a","type":"agent_message","delta":"%s"}}\n' "$1" >> "$fd/live"; }
wf_delta 첫
"$AW" wait wf-live --follow --timeout 10 > "$FH/wait-live" 2>&1 &
fv=$!
waitfor 15 grep -q 첫 "$FH/wait-live"
wf_delta 조각
if waitfor 15 grep -q 첫조각 "$FH/wait-live" && kill -0 "$fv" 2>/dev/null; then
  ok "워커가 끝나기 전에 파일에 새 말 조각이 쌓임"
else ng "워커가 끝나기 전에 파일에 진행이 보이지 않음"; fi
wf_delta 끝
echo 0 > "$fd/exit"
follow_ended wf-live
check "마지막 조각을 빠뜨리지 않고 새 줄에 성공 요약을 한 번 출력" \
  "$(printf '첫조각끝\nwf-live: done (종료 코드 0)|0')" "$(cat "$FH/wait-live")|$rc"

rm "$fd/exit"
out=$("$AW" wait wf-live --follow --timeout 1 2>&1); rc=$?
check "출력과 오류를 합쳐도 시간 초과 알림은 새 줄" \
  "$(printf '첫조각끝\n시간 초과로 기다리기를 멈춥니다: wf-live|2')" "$out|$rc"
out=$("$AW" wait wf-live --follow --idle 1 --timeout 5 2>&1); rc=$?
has_all "live 에 말이 보여도 기존 신호가 없으면 새 줄에 조용함 알림" "$out rc=$rc" \
  "$(printf '첫조각끝\nwf-live: ')" "신호가 없습니다" "rc=3"

for sig in TERM HUP INT; do
  case "$sig" in
    TERM) expected=143 ;;
    HUP) expected=129 ;;
    INT) expected=130 ;;
  esac
  if [ "$sig" = INT ]; then
    # 비대화형 셸은 & 로 띄우는 명령의 INT 를 무시합니다. 터미널처럼 기본값으로 되돌립니다.
    command -v perl >/dev/null 2>&1 || { skip 1 "perl 이 없어 INT 신호를 기본값으로 되돌릴 수 없음"; continue; }
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' "$AW" wait wf-live --follow --timeout 10 > "$FH/wait-$sig" 2>&1 &
  else
    "$AW" wait wf-live --follow --timeout 10 > "$FH/wait-$sig" 2>&1 &
  fi
  fv=$!
  waitfor 15 grep -q 첫 "$FH/wait-$sig"
  children=$(kids_of "$fv")
  descendants=$(for child in $children; do kids_of "$child"; done)
  kill -"$sig" "$fv"
  follow_ended "wait $sig"
  if [ "$rc" = "$expected" ] && kill -0 "$wf_worker" && [ -n "$descendants" ] && gone $children $descendants; then
    ok "wait 만 $sig 을 받으면 코드 $expected, 워커는 살아 있고 보기용 셸, awk, sleep 은 종료"
  else ng "wait $sig 종료 코드 $rc 또는 프로세스 정리"; fi
done

"$AW" wait wf-live --follow --timeout 10 > "$FH/wait-view" 2>&1 &
fv=$!
waitfor 15 grep -q 첫 "$FH/wait-view"
wf_view=''
for child in $(kids_of "$fv"); do
  if [ -n "$(kids_of "$child")" ]; then wf_view=$child; break; fi
done
if [ -z "$wf_view" ] || ! kill -TERM "$wf_view" || ! waitfor 15 gone "$wf_view" || gone "$fv"; then
  ng "보기용 프로세스만 따로 멈추지 못함"
fi
echo 0 > "$fd/exit"
follow_ended wait-view
check "보기만 종료해도 워커의 결과로 끝나고 요약은 새 줄" \
  "$(printf '첫조각끝\nwf-live: done (종료 코드 0)|0')" "$(cat "$FH/wait-view")|$rc"
kill "$wf_worker" 2>/dev/null; wait "$wf_worker" 2>/dev/null
rm "$fd/exit"
out=$("$AW" wait wf-live --follow --timeout 5 2>&1); rc=$?
check "사라진 프로세스 알림도 새 줄에서 시작" \
  "$(printf '첫조각끝\nwf-live: 프로세스가 사라졌습니다 (lost)|1')" "$out|$rc"

head_ "41. wait 기록 교체와 진행 출력 중단"
follow_fixture --follow sh done
echo 7 > "$fd/exit"
out=$("$AW" wait -- --follow 2>&1); rc=$?
check "-- 뒤의 --follow 는 워커 이름" "--follow: failed (종료 코드 7)|1" "$out|$rc"
has_all "이름과 옵션 구분, INT 를 무시하는 셸의 중단 방법 안내" "$("$AW" wait --help)" \
  'aw wait -- --follow' 'INT' '중단은 TERM'
for opt in --timeout --idle; do
  for value in --follow -1 1.5 ''; do
    out=$("$AW" wait fl-c "$opt" "$value" 2>&1); rc=$?
    has_all "$opt 값 [$value] 은 기다리기 전에 거절" "$out rc=$rc" "0 이상의 정수" "rc=1" "!종료 코드"
  done
done
follow_fixture wf-null claude done
printf "%s\n" "'claude' '-p' '--output-format' 'json'" > "$fd/args"
echo '{"result":null}' > "$fd/out"
for cmd in follow 'wait --follow'; do
  check "$cmd 에서 문자열이 아닌 JSON 결과와 요약을 분리" \
    "$(printf 'null\nwf-null: done (종료 코드 0)')" "$("$AW" $cmd wf-null | tail -2)"
done

wf_sleeping() {
  ps -eo ppid=,comm= | awk -v p="$1" '$1==p && $2 ~ /sleep$/ {found=1} END {exit !found}'
}
follow_fixture wf-first sh running
follow_fixture wf-next sh running
"$AW" wait wf-first wf-next --timeout 5 > "$FH/queued" 2>&1 &
fv=$!
waitfor 15 wf_sleeping "$fv"
mv "$fd" "$FH/next-record"
follow_fixture wf-next sh done
echo 0 > "$AW_HOME/workers/wf-first/exit"
follow_ended wf-next
check "첫 워커를 기다리던 중 교체된 두 번째 워커의 결과도 거절" \
  "$(printf 'wf-first: done (종료 코드 0)\nwf-next 워커 기록이 지워졌습니다.|4')" "$(cat "$FH/queued")|$rc"
for opt in '' --follow; do
  for state in running done; do
    name="wf-reuse${opt}-$state"
    follow_fixture "$name" sh running
    printf OLD > "$fd/out"
    "$AW" wait "$name" $opt --timeout 5 > "$FH/replaced" 2>&1 &
    fv=$!
    if [ -n "$opt" ]; then waitfor 15 grep -q OLD "$FH/replaced"
    else waitfor 15 wf_sleeping "$fv"; fi
    mv "$fd" "$FH/$name"
    follow_fixture "$name" sh "$state"
    echo NEW > "$fd/out"
    follow_ended "$name"
    has_all "wait${opt:+ $opt} 은 같은 이름의 새 $state 워커로 바뀌면 코드 4" \
      "$(cat "$FH/replaced") rc=$rc" '기록이 지워졌습니다' 'rc=4' '!NEW' '!종료 코드'
  done
done
follow_fixture wf-removed sh running
printf 부분끝 > "$fd/out"
"$AW" wait wf-removed --follow --timeout 5 > "$FH/removed-wait" 2>&1 &
fv=$!
waitfor 15 grep -q 부분끝 "$FH/removed-wait"
rm -rf "$fd"
follow_ended wf-removed
check "원본이 사라져도 일반 명령의 마지막 조각과 삭제 알림을 분리" \
  "$(printf '부분끝\nwf-removed 워커 기록이 지워졌습니다.|4')" "$(cat "$FH/removed-wait")|$rc"

mkdir "$FH/tmp"
follow_fixture wf-temp codex running
: > "$fd/out"; wf_delta 시작
env TMPDIR="$FH/tmp" "$AW" wait wf-temp --follow --timeout 5 > "$FH/temp-out" 2>&1 &
fv=$!
waitfor 15 grep -q 시작 "$FH/temp-out"
rm -rf "$FH/tmp"/aw-wait.*
echo 0 > "$fd/exit"
follow_ended wf-temp
check "진행용 임시 폴더가 사라져도 성공 결과와 요약을 유지" \
  "$(printf '시작\nwf-temp: done (종료 코드 0)|0')" "$(cat "$FH/temp-out")|$rc"

# 첫 줄을 읽은 뒤 나머지는 파이프에 막아 두고, 기록이 사라진 뒤에 마저 읽습니다.
mkfifo "$FH/pipe"
follow_fixture wf-faildel codex done
echo 7 > "$fd/exit"; : > "$fd/out"
wf_delta '첫줄\n'
awk 'BEGIN {for (i=0; i<30000; i++) print "{\"type\":\"item.delta\",\"item\":{\"id\":\"a\",\"type\":\"agent_message\",\"delta\":\"123456789012345678901234567890123456\"}}"}' >> "$fd/live"
"$AW" wait wf-faildel --follow > "$FH/pipe" 2>&1 &
fv=$!
exec 6< "$FH/pipe"
IFS= read -r first <&6
rm -rf "$fd"
tail -1 <&6 > "$FH/last"
exec 6<&-
follow_ended wf-faildel
check "지난 조각 3만 개를 보내는 중에 기록을 지워도 원래 실패를 보고" \
  "첫줄|wf-faildel: failed (종료 코드 7)|1" "$first|$(cat "$FH/last")|$rc"

follow_fixture wf-block codex running
: > "$fd/out"; wf_delta '첫줄\n'
awk 'BEGIN {printf "{\"type\":\"item.delta\",\"item\":{\"id\":\"a\",\"type\":\"agent_message\",\"delta\":\""
  for (i=0; i<100000; i++) printf "0123456789"
  print "\"}}"}' >> "$fd/live"
for mode in timeout TERM closed success failure; do
  rm -f "$fd/exit"
  env TMPDIR="$FH/tmp" "$AW" wait wf-block --follow --timeout 2 > "$FH/pipe" 2> "$FH/pipe-err" &
  fv=$!
  exec 6< "$FH/pipe"
  IFS= read -r first <&6
  children=$(kids_of "$fv")
  descendants=$(for child in $children; do kids_of "$child"; done)
  expected=2
  case "$mode" in
    TERM) kill -TERM "$fv"; expected=143 ;;
    closed) exec 6<&- ;;
    success) exec 6<&-; echo 0 > "$fd/exit"; expected=0 ;;
    failure) exec 6<&-; echo 7 > "$fd/exit"; expected=1 ;;
  esac
  if ! waitfor 18 gone "$fv"; then
    ng "파이프 시험 $mode 에서 출력 때문에 대기가 끝나지 않음"
    exec 6<&-
  fi
  exec 6<&-
  follow_ended "$mode"
  if [ "$first" = 첫줄 ] && [ "$rc" = "$expected" ] && gone $children $descendants && [ -z "$(ls -A "$FH/tmp")" ]; then
    ok "파이프 시험 $mode 에서 코드 $expected, 하위 프로세스와 임시 폴더 정리"
  else ng "파이프 시험 $mode 종료 코드 $rc 또는 정리"; fi
  if [ "$expected" = 2 ]; then has "$mode 에서 오류 출력으로 시간 초과 알림" "$(cat "$FH/pipe-err")" "시간 초과"; fi
done

head_ "42. wait 시작 전 교체, 실행 폴더 삭제와 출력 경계"
follow_fixture -- sh done
echo 7 > "$fd/exit"
out=$("$AW" wait fl-c -- 2>&1); rc=$?
check "마지막 -- 도 워커 이름으로 기다림" \
  "$(printf 'fl-c: done (종료 코드 0)\n--: failed (종료 코드 7)|1')" "$out|$rc"
check "-- 하나만 있어도 같은 이름의 워커를 기다림" "--: failed (종료 코드 7)" "$("$AW" wait --)"
has_all "wait 도움말에 이름 -- 와 기록 삭제, 교체 시 코드 4 안내" \
  "$("$AW" wait --help)" "aw wait ok --" "4 워커 없음 또는 대기 중 기록 삭제나 교체"
has_all "README에 대기 코드 4와 정상 출력 마무리의 시간 제한 안내" \
  "$(cat "$SRC_DIR/README.md")" '| `4` | 워커가 없거나 대기 중 기록이 삭제되거나 교체됨' '출력 파이프가 막히면'
has "스킬에 기다리던 기록이 지워지거나 교체될 때 코드 4 안내" \
  "$("$AW" skill show)" '코드 4는 워커가 없거나 대기 중 기록이 삭제되거나 교체'

# 처음 확인한 뒤 시작 시각을 구할 때 폴더를 바꿉니다. 새 활동은 한 글자도 내면 안 됩니다.
mkdir "$FH/early"
cat > "$FH/early/date" <<'FAKE'
#!/bin/sh
if [ "$1" = +%s ] && [ -d "$F_NEXT" ]; then
  mv "$F_OLD" "$F_OLD.moved" && mv "$F_NEXT" "$F_OLD" || exit 1
fi
exec "$F_DATE" "$@"
FAKE
chmod +x "$FH/early/date"
for opt in '' --follow; do
  name="wf-early$opt"
  follow_fixture "$name" sh done
  echo 7 > "$fd/exit"; echo OLD > "$fd/out"
  mkdir "$FH/new-worker"
  echo 0 > "$FH/new-worker/exit"; echo NEW > "$FH/new-worker/out"
  out=$(env PATH="$FH/early:$PATH" F_OLD="$fd" F_NEXT="$FH/new-worker" F_DATE="$(command -v date)" \
    "$AW" wait "$name" $opt 2>&1); rc=$?
  check "wait${opt:+ $opt} 시작 전 단일 워커 교체를 진행 출력 전에 거절" \
    "$name 워커 기록이 지워졌습니다.|4" "$out|$rc"
done

for mode in success failure timeout multiple follow; do
  name="wf-cwd-$mode"
  follow_fixture "$name" sh running
  echo 진행 > "$fd/out"
  mkdir "$FH/cwd"
  case "$mode" in
    multiple) args=fl-c ;;
    follow) args=--follow ;;
    timeout) args='--timeout 1' ;;
    *) args='' ;;
  esac
  (cd "$FH/cwd" && exec "$AW" wait "$name" $args) > "$FH/cwd-log" 2>&1 &
  fv=$!
  waitfor 15 wf_sleeping "$fv"
  rmdir "$FH/cwd"
  expected="$name: done (종료 코드 0)|0"
  case "$mode" in
    timeout) expected="시간 초과로 기다리기를 멈춥니다: $name|2" ;;
    failure) echo 7 > "$fd/exit"; expected="$name: failed (종료 코드 7)|1" ;;
    multiple) echo 0 > "$fd/exit"; expected=$(printf '%s: done (종료 코드 0)\nfl-c: done (종료 코드 0)|0' "$name") ;;
    follow) echo 0 > "$fd/exit"; expected=$(printf '진행\n%s' "$expected") ;;
    *) echo 0 > "$fd/exit" ;;
  esac
  follow_ended "$name"
  check "실행 폴더가 사라져도 $mode 대기 결과와 요약 유지" "$expected" "$(cat "$FH/cwd-log")|$rc"
done

sleep 30 &
wf_keeper=$!
for name in wf-idle-a wf-idle-b; do
  follow_fixture "$name" sh running
  echo "$wf_keeper" > "$fd/pid"; echo "started=$(date +%s)" >> "$fd/meta"
done
"$AW" wait wf-idle-a wf-idle-b --idle 3 --timeout 9 > "$FH/idle-reuse" 2>&1 &
fv=$!
waitfor 15 wf_sleeping "$fv"
mv "$fd" "$FH/idle-old"
follow_fixture wf-idle-b sh running
echo "$wf_keeper" > "$fd/pid"
for i in 1 2 3 4; do echo 진행 >> "$AW_HOME/workers/wf-idle-a/out"; sleep 1; done
follow_ended wf-idle-b
check "다음 조용함 검사에서 교체된 워커의 신호를 쓰지 않고 코드 4" \
  "wf-idle-b 워커 기록이 지워졌습니다.|4" "$(cat "$FH/idle-reuse")|$rc"
kill "$wf_keeper" 2>/dev/null; wait "$wf_keeper" 2>/dev/null

wf_only_sleep() {
  ps -eo ppid=,comm= | awk -v p="$1" '$1==p && $2 !~ /sleep$/ {other=1} END {exit other}'
}
for mode in delete truncate newline alert; do
  name="wf-out-$mode"
  follow_fixture "$name" sh running
  printf 부분끝 > "$fd/out"
  if [ "$mode" = newline ]; then printf '\n' >> "$fd/out"; fi
  "$AW" wait "$name" --follow --timeout 5 > "$FH/out-log" 2>&1 &
  fv=$!
  waitfor 15 grep -q 부분끝 "$FH/out-log"
  if [ "$mode" = truncate ]; then : > "$fd/out"; else rm "$fd/out"; fi
  if [ "$mode" = alert ]; then
    kill -STOP "$fv"
    echo 0 > "$fd/exit"
    waitfor 10 wf_only_sleep "$fv"
    rm -rf "$fd"
    kill -CONT "$fv"
    expected="$name 워커 기록이 지워졌습니다.|4"
  else
    echo 0 > "$fd/exit"
    expected="$name: done (종료 코드 0)|0"
  fi
  follow_ended "$name"
  check "out 변경($mode) 뒤 실제 출력에 맞춰 줄을 한 번만 닫음" \
    "$(printf '부분끝\n%s' "$expected")" "$(cat "$FH/out-log")|$rc"
done

# 출력을 읽지 않는 동안 보기 셸만 강제로 끝내도 파이프를 닫기 전에 하위 프로세스가 끝나야 합니다.
for agent in codex sh; do
  name="wf-kill-$agent"
  follow_fixture "$name" "$agent" running
  if [ "$agent" = codex ]; then
    : > "$fd/out"; wf_delta '첫줄\n'
    for i in 1 2 3 4; do tail -1 "$AW_HOME/workers/wf-block/live" >> "$fd/live"; done
  else
    echo 첫줄 > "$fd/out"
    for i in 1 2 3 4; do tail -1 "$AW_HOME/workers/wf-block/live" | tr -d '\n' >> "$fd/out"; done
  fi
  env TMPDIR="$FH/tmp" "$AW" wait "$name" --follow --timeout 2 > "$FH/pipe" 2> "$FH/kill-err" &
  fv=$!
  exec 6< "$FH/pipe"
  IFS= read -r first <&6
  children=$(kids_of "$fv")
  wf_view=''
  for child in $children; do
    if [ -n "$(kids_of "$child")" ]; then wf_view=$child; break; fi
  done
  descendants=$(kids_of "$wf_view")
  if [ -z "$wf_view" ] || ! kill -KILL "$wf_view" || ! waitfor 18 gone "$fv" || ! waitfor 10 gone $children $descendants; then
    ng "$agent 보기 셸 강제 종료 뒤 출력 파이프에 걸린 프로세스가 남음"
  else ok "$agent 보기 셸 강제 종료 뒤 출력 파이프를 닫기 전에 모든 프로세스를 정리"; fi
  exec 6<&-
  follow_ended "$name"
  check "$agent 보기 셸 강제 종료와 무관하게 시간 초과로 종료" "첫줄|2" "$first|$rc"
done

printf '\n통과 %d / 실패 %d / 건너뜀 %d\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
