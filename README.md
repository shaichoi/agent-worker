# agent-worker (`aw`)

아무 CLI 명령이나 백그라운드 워커로 돌리고, 상태·출력·종료 코드를 추적하는 러너입니다.
에이전트 종류를 가리지 않습니다 — `claude`, `codex`, `aider`, 빌드 스크립트가 전부 같은 방식입니다.

```
$ aw run -n refactor -- claude -p --output-format stream-json --verbose "이 모듈 정리해줘"
워커 시작: refactor
  디렉터리: /home/me/proj
  명령: claude -p --output-format stream-json --verbose 이 모듈 정리해줘
  보기: aw logs refactor -f    기다리기: aw wait refactor    결과: aw result refactor

$ aw list
이름               상태     코드  경과     명령
refactor           running  -     42s      claude -p --output-format stream-json --verbose 이 모듈…

$ aw wait refactor && aw result refactor --field result
```

## 0.33.1에서 바뀐 점

- macOS에서 `--profile pool`이 로그인하지 않은 Claude 계정을 고르던 문제를 고쳤습니다.
  계정 폴더에 자격 증명 파일이 없으면 `claude auth status`로 로그인 여부를 확인합니다.
  키체인으로 로그인한 계정은 계속 후보에 포함됩니다.
- macOS 기본 셸인 `/bin/sh`(bash 3.2)에서도 전체 시험을 실행할 수 있습니다.
  실행할 수 없는 시험은 이유와 개수를 표시합니다.

## 빠른 시작

도구 안에 필요한 내용이 다 들어 있습니다. README 없이 `aw help` 만 봐도 쓸 수 있고,
에이전트별 호출법과 주의할 점은 `aw help agents` 에 있습니다.


```sh
aw run -n job -- claude -p --output-format stream-json --verbose "이 저장소에 테스트를 추가해줘"
aw follow job                       # 진행 보기 (Ctrl-C 로 빠져나와도 워커는 계속)
aw wait job && aw result job --field result
aw rm job
```

## 왜 에이전트별 도구가 아닌가

에이전트마다 다른 건 세 가지뿐입니다 — 프롬프트를 어떻게 넣는지, 인증을 어떻게 잡는지,
결과가 어떤 형식인지. 나머지(백그라운드로 떼어내기, 출력 보관, 종료 코드, 작업 공간 격리)는
전부 똑같습니다. 그래서 `aw`는 명령을 **그대로** 받고 그 세 가지만 거들어 줍니다.

- 프롬프트 → `--stdin-file` 로 표준 입력에 물림 (기본 표준 입력은 `/dev/null`이라 멈추지 않음)
- 인증 → `--env KEY=VAL` 통과. claude·codex·agy 는 `--profile` 로 [계정](#여러-계정-aw-profile)을 고름
- 결과 → 그냥 stdout 파일. JSON이면 `--field` 로 값 하나 꺼내기

## 요구사항

- POSIX 셸과 표준 도구 (`sed`, `awk`, `find`, `git`은 worktree 쓸 때만)
- `python3`, `jq` 필요 없음

## 설치

```sh
curl -fsSL https://raw.githubusercontent.com/shaichoi/agent-worker/main/install.sh | sh
```

실행 파일을 `~/.local/bin` 에 놓고, 무인 실행용 [기본 옵션](#기본-옵션-권한-우회-모델)(권한 우회, 기본 모델)을 켜고, 에이전트들이 `aw` 를 쓸 수 있게 하는
[스킬](#에이전트가-aw-를-쓰게-하기-스킬)을 넣을지 에이전트마다 묻고, PATH 를 확인합니다. 셸 설정은 건드리지 않습니다.
다시 돌리면 최신으로 덮어씁니다(기본 옵션 파일은 그대로 둡니다. 새로 생긴 권장값은 `aw defaults` 가 알려 줍니다).
설치한 뒤 무엇이 갖춰졌는지는 `aw setup` 으로 점검합니다. 지우려면 [`aw uninstall`](#제거).

| 옵션 | 스킬 |
| --- | --- |
| (없음) | 터미널이면 찾은 에이전트마다 묻고 넣음 (기본 아니오). 터미널이 없으면(스크립트, CI) 새로 넣지 않음 |
| `--skill` | 찾은 에이전트 전부에 묻지 않고 넣음 |
| `--skill=claude,agy` | 고른 에이전트에만 넣음 |
| `--no-skill` | 아예 건드리지 않음 |

이미 넣어 둔 스킬은 `--no-skill` 이 아니면 묻지 않고 새 버전으로 바꿉니다(전에 고른 것이라서).
`curl … | sh` 로 받아도 터미널(`/dev/tty`)로 묻습니다. 옵션은 `sh -s --` 뒤에 줍니다.

```sh
curl -fsSL https://raw.githubusercontent.com/shaichoi/agent-worker/main/install.sh | sh -s -- --skill=claude,codex
```

`--no-defaults` 를 주면 기본 옵션은, `--no-brief` 를 주면 [워커 지시문](#워커-지시문-brief)은 켜지 않습니다.

실행 파일 하나만 원하면 이것으로 충분합니다. `source` 도 필요 없습니다.

```sh
curl -fsSL https://raw.githubusercontent.com/shaichoi/agent-worker/main/aw -o ~/.local/bin/aw && chmod +x ~/.local/bin/aw
```

> 저장소가 **Private** 이면 위 raw URL 은 인증 없이 열리지 않습니다(404).
> 그때는 아래 `git clone` 을 쓰거나, 이미 설치된 곳에서 파일 하나만 옮기세요.
> `scp ~/.local/bin/aw 서버:~/.local/bin/aw`

```sh
git clone git@github.com:shaichoi/agent-worker.git
cd agent-worker
./install.sh            # 설치 옵션: ./install.sh --help
```

## 명령

| 명령 | 하는 일 |
| --- | --- |
| `aw run [옵션] -- <명령...>` | 워커를 백그라운드로 띄움 |
| `aw list [--json] [--state S] [--name 글롭] [--tag T] [--agent A] [--limit N]` | 목록과 상태. [기계로 읽기](#기계로-읽기-list---json-status---json) |
| `aw status <이름> [--json]` | 하나의 상세 (`--json` 은 `aw list --json` 의 한 줄과 같은 객체) |
| `aw logs <이름> [-f] [-n N]` | 표준 출력 (`-f` 는 따라가기) |
| `aw errs <이름>` | 표준 오류 |
| `aw peek [이름...]` | [진행 상황](#진행-상황-보기): 지금 도는 명령, 최근 활동, worktree 변경 |
| `aw follow <이름> [-n 줄수]` | 한 워커의 최근 활동과 새로 쓰는 말을 끝까지 이어 보기 |
| `aw watch [이름...] [-i 초]` | `peek` 을 몇 초마다 다시 그림 (Ctrl-C 해도 워커는 계속) |
| `aw result <이름> [--field K]` | 출력 전문, 또는 JSON 필드 하나 |
| `aw resume <이름> [--fork] -- '프롬프트'` | 그 워커의 [대화를 이어서](#대화-이어하기) 새 워커로 (같은 모델·수준). `--fork` 는 새 세션으로 갈라짐 |
| `aw resume --list [-d 경로] [--json]` | 이어할 만한 워커: 모델·수준, 캐시가 살아 있을지, 문맥 크기, 작업 첫 줄 |
| `aw wait <이름...> [--timeout N] [--idle N]` | 끝날 때까지 대기 (실패면 0이 아닌 코드). `--idle` 은 [조용함](#조용할-때-생각-중인가-멈췄나) 알림 |
| `aw wait <이름> --follow [-n 줄수] [--idle 초] [--timeout 초]` | 한 워커를 기다리면서 말과 도구 호출을 이어 보기 |
| `aw say <이름> [--now\|--interrupt] -- '메시지'` | 도는 claude·agy·devin·codex 워커에 [같은 세션으로 메시지](#도는-중에-메시지-넣기-aw-say)를 넣음 |
| `aw handoff <이름> [--to 에이전트[:모델[@수준]]] [-n 새이름]` | 같은 폴더·worktree 에서 [새 세션의 워커로 교체](#워커-교체-aw-handoff) (인계 메모를 넘김) |
| `aw stop <이름...>` | 프로세스 그룹째 종료 |
| `aw rm <이름...>` / `aw clean [--all]` | 기록 정리 (worktree 도 함께) |
| `aw prune [--dry-run]` | 프로세스가 사라진 워커(`lost`)만 정리. 그룹에 산 것이 있거나 worktree 에 변경이 있으면 남김 |
| `aw contexts` | 에이전트별 컨텍스트 한도 표 |
| `aw defaults [get\|set\|unset]` | [기본 옵션](#기본-옵션-권한-우회-모델)(권한, 모델) 보기 / 바꾸기. `--init` 은 권장값으로 켜기 |
| `aw models [에이전트] [--refresh]` | 설치된 CLI 의 [모델 목록](#모델-목록-aw-models). 기본 옵션의 모델이 목록에 없으면 CLI 기본으로 |
| `aw brief [--init]` | [워커 지시문](#워커-지시문-brief) 확인 / 권장값으로 켜기 |
| `aw pick [on\|off\|key]` / `aw pick -- '작업'` | (실험용) Jev 가 [작업에 맞는 에이전트·모델을 골라](#에이전트-고르기-aw-pick-실험용) 워커를 띄움 |
| `aw skill [install\|remove] [에이전트...]` | 에이전트용 [스킬](#에이전트가-aw-를-쓰게-하기-스킬) 상태 / 넣기 / 빼기 |
| `aw profile [add\|login\|rm\|pool\|use\|set\|token] [claude\|codex\|agy] [이름]` | [여러 계정](#여러-계정-aw-profile): 목록(로그인한 계정, 최근 사용량), 만들기, 로그인, 지우기, 계정 풀, `--profile` 없이 쓸 계정, 계정별 모델·수준, claude 의 [긴 토큰](#claude-의-긴-토큰-claude-setup-token) |
| `aw gateway [add\|key\|models\|rm] [이름]` | OpenGateway 등 [게이트웨이의 모델](#게이트웨이-aw-gateway)을 codex·claude 프로필로. 키 넣기/빼기 |
| `aw setup` | 설치 점검 (터미널에서는 빠진 것마다 물어봄) |
| `aw uninstall [--yes] [--dry-run]` | 워커 기록·설정·스킬·실행 파일을 모두 [제거](#제거) (터미널이면 한 번 물음) |
| `aw version [--check [on\|off]]` | 버전, [새 판 확인](#새-버전-확인과-올리기-aw-update) (하루 한 번 뒤에서, 끄기 `--check off`) |
| `aw update [-y] [--force]` | 새 판이면 한 번 묻고 공식 install.sh 로 올림 (`-y` 는 묻지 않음, 스킬도 새 판으로) |
| `aw help [주제]` | 도움말. 주제: `agents` `defaults` `files` `limits` `peek` `follow` `brief` `pick` `models` `gateway` `resume` |

`aw ls` 는 `aw list` 의 별칭입니다. `aw logs` 의 `-n` 기본값은 40줄입니다.

`aw wait` 의 종료 코드는 스크립트에서 바로 쓸 수 있습니다.

| 코드 | 뜻 |
| --- | --- |
| `0` | 기다린 워커가 전부 정상 종료 |
| `1` | 하나 이상 실패했거나 프로세스가 사라짐(`lost`) |
| `2` | `--timeout` 으로 지정한 시간을 넘김 |
| `3` | `--idle` 로 지정한 시간 동안 아무 신호가 없음 (워커는 끊지 않음) |
| `4` | 워커가 없거나 대기 중 기록이 삭제되거나 교체됨 |

```sh
if aw wait build test; then echo "둘 다 성공"; else echo "실패한 워커 있음"; aw list; fi
```

### `run` 옵션

| 옵션 | 설명 |
| --- | --- |
| `-n, --name <이름>` | 워커 이름 (기본: 명령 이름 + 번호) |
| `-d, --dir <경로>` | 실행 디렉터리 (기본: 현재) |
| `-w, --worktree <브랜치>` | 새 git worktree를 만들어 거기서 실행 |
| `-f, --stdin-file <파일>` | 표준 입력으로 물릴 파일 |
| `-e, --env KEY=VAL` | 환경변수 (여러 번 가능) |
| `--tag <문자열>` | 분류용 꼬리표 |
| `--profile <이름>` | claude·codex·agy 의 [계정](#여러-계정-aw-profile) (`CLAUDE_CONFIG_DIR`·`CODEX_HOME` 을 그 계정 폴더로, agy 는 명령에 `--gemini_dir <계정 폴더>`). `default` 는 기본 계정, `pool` 은 계정 풀에서 최근 사용량이 가장 적은 계정. 늘 쓰려면 `AW_CLAUDE_PROFILE`·`AW_CODEX_PROFILE`·`AW_AGY_PROFILE` |
| `--max-input-tokens N` | 컨텍스트 경고 기준을 직접 지정 (`0`이면 끄기) |
| `--no-defaults` | 에이전트별 기본 옵션을 붙이지 않음 |
| `--no-brief` | 워커 지시문을 붙이지 않음 |
| `--no-say` | Claude와 Codex 워커에서 [메시지 받기](#도는-중에-메시지-넣기-aw-say)를 끔 |
| `--acp` / `--no-acp` | [ACP 로](#acp-로-띄우기-기본---no-acp-로-끔) 띄움 / `-p` 로 띄움. agy·devin 은 기본이 ACP(늘 `-p` 로: `AW_ACP=0`) |
| `--app-server` / `--no-app-server` | Codex에서 [app-server로 띄우기](#codex-app-server로-띄우기) 또는 exec로 띄우기. 기본은 exec, 늘 켜려면 `AW_APP_SERVER=1` |
| `--no-token` | claude 계정에 넣어 둔 [긴 토큰](#claude-의-긴-토큰-claude-setup-token) 대신 로그인으로 (늘: `AW_NO_TOKEN=1`) |

## 쓰는 법

긴 작업을 던져 놓고 다른 일 하기:

```sh
aw run -n bigjob -f task.md -- claude -p --output-format stream-json --verbose
aw follow bigjob         # 말과 도구 호출을 이어 읽기 (출력 원문은 aw logs bigjob -f)
```

여러 개를 병렬로 돌리고 전부 기다리기:

```sh
for m in auth billing search; do
  aw run -n "test-$m" -- sh -c "npm test -- $m"
done
aw wait test-auth test-billing test-search
aw list
```

서로 파일을 건드릴 위험이 있으면 worktree로 떼어 놓기:

```sh
aw run -n featA -w feat/a -- claude -p "A 기능 구현"
aw run -n featB -w feat/b -- claude -p "B 기능 구현"
```

각 워커는 `<저장소>/.aw-worktrees/<이름>`에서 새 브랜치로 돌고, `aw rm`이 worktree까지 정리합니다.
`aw`가 만든 worktree만 지우고 사용자가 만든 것은 건드리지 않습니다.

## 워커 교체 (aw handoff)

워커를 새 세션의 워커로 바꿉니다. worktree·브랜치·고치던 파일은 그대로 두고 에이전트(또는 같은 에이전트의 새 세션)만
바꿉니다. 대화가 너무 길어 도구를 부를 때마다 긴 문맥을 다시 읽느라 한도를 빨리 쓰거나, 한도에 걸렸거나, 다른
에이전트로 넘기고 싶을 때 씁니다. 같은 세션을 잇는 `aw resume` 과 달리 긴 문맥은 버리고 저장소와 인계 메모로 넘깁니다.
여러 에이전트로 큰 일을 나눠 한 사례(Project Neumann: 문맥 50만 토큰을 넘긴 세션은 커밋하고 15줄 인계 메모를 쓰게 한 뒤
새 세션에 넘김, Claude 가 한도에 닿자 Codex 가 넘겨받음)를 참고했습니다.

```sh
aw handoff job                         # 같은 에이전트의 새 세션으로 (이름은 job-h1)
aw handoff job --to codex              # codex 로
aw handoff job --to claude:claude-opus-5-5@xhigh -n job-claude
aw handoff job --no-ask                # 앞 워커에게 묻지 않고 aw 가 쓴 메모만
```

1. **인계 메모**(앞 워커 폴더의 `handoff.md`)를 만듭니다. aw 가 원래 작업(이어 온 사슬의 처음 작업과 그 뒤 준 지시),
   폴더·브랜치, git 상태(커밋 안 된 변경, 바뀐 양, 최근 커밋), 앞 워커의 마지막 답과 끝난 사유를 적습니다.
2. **앞 워커가 아직 답할 수 있으면** 지금 하던 일을 멈추고 커밋한 뒤 15줄 인계 메모(끝낸 것·남은 것·조심할 것·확인할
   테스트)를 마지막 답으로 쓰게 해 덧붙입니다. 도는 중이면 `aw say --interrupt`, 끝났으면 `aw resume`(`<이름>-note1`)으로
   묻습니다. **한도에 걸려 끝났으면 묻지 않습니다**(그 계정으로는 답할 수 없음). `--wait 초`(기본 600) 안에 못 쓰면 멈추고
   aw 가 쓴 메모만 씁니다. 도는 중에 메시지를 못 받는 워커는 멈춘 뒤 이어서 묻습니다.
3. **앞 워커가 확실히 끝난 뒤** 같은 폴더(`-d`, worktree 를 새로 만들지 않음)에서 새 워커를 띄웁니다. 명령은 그
   에이전트의 정석 호출이고 이어하기 옵션 없이 새 세션입니다. 프롬프트는 "이어받는다" 는 안내와 인계 메모입니다.
4. **worktree 의 주인을 새 워커로** 옮깁니다. 앞 워커를 `aw rm` 해도 worktree 는 남고, 마지막 주인을 지울 때 지워집니다.
   넘겨받은 워커를 또 넘기면 원래 작업만 다시 적어(`task.txt`) 메모가 겹겹이 쌓이지 않습니다.

- 새 워커에 `--profile`, `-e`, `--tag`, `--no-defaults`, `--no-brief`, `--no-acp`, `--no-say`, `--no-token`,
  `--app-server`, `--no-app-server` 를 넘길 수 있습니다.
- 기계로: `aw status <새 워커> --json` 의 `handed_from`, 앞 워커의 `handed_to`.
- **넘기는 대상은 사슬의 끝 워커**입니다. 한 번 넘긴 워커를 주면 넘기지 않고 지금 일을 가진 워커를 알려 줍니다. 앞
  에이전트로 되돌리는 것도 끝 워커를 넘기면 됩니다(`aw handoff A-h1 --to claude`, 새 세션).
- **넘겨받은 쪽이 지워졌으면 다시 넘길 수 있습니다.** 재부팅 뒤 `aw prune`(lost 만 지움), 실패한 워커를 `aw rm` 으로
  치웠을 때 등입니다. 넘겨받은 워커를 지울 때 앞 워커 폴더에 흔적(`handoff.gone.<이름>.md`: 상태, 사유, 마지막 답, 세션,
  또 넘긴 곳)을 남기고, 다시 넘길 때 그 흔적과 처음 넘긴 뒤 생긴 커밋, 처음 인계 메모(`handoff.N.md`)를 메모에 넣습니다.
  새 워커에게는 "기록이 지워졌으니 git log·status·diff 로 그동안의 일부터 확인하고, 이전 메모와 견줘 끝난 것과 남은 것을
  정리한 뒤 이어 가라" 고 지시합니다. 앞 워커에게는 묻지 않습니다(넘긴 뒤의 일을 모름). worktree 가 같이 지워졌으면
  브랜치에서 같은 자리에 다시 만듭니다(커밋 안 됐던 변경은 없음). 사슬 중간만 지워졌으면 끝 워커를 알려 줍니다.
  종료 코드는 0 띄움, 4 그런 워커 없음, 1 그 밖. 새 워커를 못 띄우면 메모 경로와 다시 띄울 명령을 알려 줍니다.
- 언제 넘길지는 부르는 쪽이 정합니다. 한도는 `limit`·`reason`·`resets_at`, 문맥 크기는 `aw resume --list` 가 보여 줍니다.

## 도는 중에 메시지 넣기 (aw say)

도는 claude 워커를 멈추지 않고 같은 세션에 메시지를 넣습니다. 방향이 틀린 걸 보고 바로잡거나 일을 더할 때 씁니다.

```sh
aw run -n c1 -- claude -p --output-format stream-json --verbose "로그인 버그를 고쳐줘"
aw say c1 -- "테스트도 같이 추가해줘"               # 지금 도는 도구가 끝나면 같은 턴 안에서 반영
aw say c1 --now -- "그건 그만하고 README 부터"      # 도구가 끝나면 하던 턴을 끊고 이 메시지로
aw say c1 --interrupt -- "빌드 멈추고 설정부터 봐"  # 도는 도구를 바로 끊고 이 메시지로
aw say c1 -f more.md                                # 파일 내용을 메시지로
```

- **claude, agy·devin(ACP, 기본), codex 가 됩니다.** agy·devin 은 [아래](#acp-로-띄우기-기본---no-acp-로-끔)에 따로 적습니다.
  claude 는 `claude -p --output-format stream-json` 으로 띄우면 aw 가 알아서 받을 수 있게 둡니다.
  claude 의 `--input-format stream-json` 으로 표준 입력을 열어 두고, 프롬프트(지시문 포함)를 그 첫 줄로 넣습니다.
  이 모드에서는 인자의 프롬프트를 claude 가 무시해서입니다(실측). `aw status`·`aw list` 의 명령에는 프롬프트가
  그대로 보이고, `aw resume` 도 똑같이 잇습니다. 끄려면 `aw run --no-say`(또는 `AW_NO_SAY=1`)입니다.
- **언제 끝나나:** 넣은 메시지가 모두 전달되고(`--replay-user-messages` 의 되돌림으로 셈) 그 뒤 결과가 나오면 aw 가
  입력을 닫고, claude 는 1~2초 안에 끝납니다(실측). 일하는 도중에 닫혀도 claude 는 그 턴을 마치고 끝납니다(실측).
  그래서 마지막 메시지에 대한 답이 `aw result --field result` 입니다.
- **늦으면 거절:** 일을 마치고 입력을 닫은 뒤에 넣으면 거절하고 `aw resume` 을 알려 줍니다. 끝난 워커도 같습니다.
  `aw peek`·`aw status` 에 넣은 메시지 수와 그중 전달된 수가 보입니다.
- **agy(ACP):** 같은 세션에 `session/prompt` 를 하나 더 보냅니다. agy 는 도는 턴에 새 프롬프트가 오면 도는 도구는
  끝까지 두고 그 메시지를 같은 턴에 합쳐 이어 갑니다(실측 1.5.12: `sleep 6; echo AAA` 를 돌리는 중에 "끝에 BBB 를
  덧붙여" 를 넣자 답이 `AAA\nBBB`). 그래서 `--now` 는 기본과 같고, `--interrupt` 는 먼저 `session/cancel` 로 도는
  턴을 끊습니다(1초 안에, 도는 명령은 실패로). 취소가 끝나기 전에 보낸 프롬프트는 agy 가 거절해서("the running
  prompt is being cancelled; wait for it to finish", 실측) aw 가 끊긴 턴의 응답을 기다렸다가 보냅니다. 마지막으로 보낸
  프롬프트의 응답이 오면 끝입니다.
- **devin(ACP):** agy 와 같게 다룹니다. devin 도 도는 턴에 합치는데, 합친 프롬프트들이 턴이 끝날 때 한꺼번에
  응답합니다(실측 3000.11.3: `sleep 12; echo AAA` 중에 "BBB 도" 를 넣자 답이 `AAA
BBB`). `--interrupt` 는 바로
  `cancelled` 로 끊기고, 끊긴 턴이 끝나기 전에 보낸 프롬프트는 그 턴에 삼켜지므로 aw 가 기다렸다가 보냅니다(실측: 30초
  명령을 끊고 3초 만에 새 메시지에 답).
- **codex(`exec`):** 도는 턴에 넣을 길이 없습니다(`codex queue` 는 다음 턴 대기열이라 exec 가 끝나면 쓰이지 않음, 실측 0.174).
  그래서 aw 가 메시지를 받아 두었다가(`chain.q`) 지금 턴이 끝나면 같은 세션으로 이어 돌립니다:
  `codex exec <exec 옵션> resume <세션> <모델·수준> '메시지'`. 출력은 같은 `out` 에 이어 붙고, 메시지 자리에는
  `{"type":"aw.say",…}` 줄이 남습니다. `--interrupt` 는 지금 codex 를 끊고(TERM) 바로 그 메시지로 잇습니다(실측 0.174:
  `sleep 25` 중에 끊고 14초 만에 첫 명령을 기억해 답함). `--now` 는 기본과 같습니다. 끄려면 `aw run --no-say`.
- **Codex(app-server)**는 `--app-server`로 띄웠을 때 `aw say`와 `aw say --now`를 도는 턴에 보냅니다(`turn/steer`).
  턴 사이에 받은 메시지는 새 턴에서 시작합니다(`turn/start`). `--interrupt`는 도는 턴을 끊고 같은 세션에서 새 턴을 시작합니다.
  `aw status`와 `aw peek`의 전달 수는 서버가 메시지를 받았다고 응답하면 늘어납니다.
- **kiro-cli** 는 ACP(`kiro-cli acp`)가 있지만 아직 다루지 않습니다. 멈추고 `aw resume` 으로 같은 세션을 잇습니다.
- **`--interrupt` 는 메시지와 함께만** 받습니다. 끊기만 하면 결과가 안 나올 수 있어(그러면 입력을 닫을 때를 모름)
  워커가 끝나지 않을 수 있어서입니다. 그냥 멈추려면 `aw stop` 입니다.
- claude 가 입력을 읽지 않고 끝나도(오류 등) 워커는 그 코드로 끝납니다. aw 는 `tail -f inbox | claude` 로 띄우고,
  claude 가 끝나면 그 자리에서 `tail` 을 끊습니다.

## 진행 상황 보기

한 워커가 하는 일을 따라 읽으려면 `aw follow <이름>` 을 씁니다. 화면을 지우지 않고 아래로 이어 써서
위로 스크롤해 앞의 말도 볼 수 있습니다. 처음에는 `aw peek` 처럼 최근 활동 6개를 보여 줍니다.
말 한 덩어리는 여러 줄이어도 활동 하나로 셉니다.

```sh
aw follow review         # 최근 활동부터 이어 보기
aw follow review -n 0    # 지금부터 들어오는 것만 보기
```

- Codex의 `--app-server`, agy와 devin의 ACP, kiro-cli의 `stream-json` 은 말 조각을 받는 대로 이어 씁니다.
  Claude의 `stream-json` 과 Codex의 기본 `exec --json` 은 말 한 덩어리가 완성될 때마다 보여 줍니다.
- 생각은 시작할 때만 `생각 중` 으로 알립니다. 도구 호출은 `도구`, 명령은 `$` 와 `명령 끝`,
  바뀐 파일은 `파일` 로 표시합니다. 긴 인자는 한 줄에 맞춰 줄입니다.
- 일반 명령은 표준 출력을 그대로 보여 줍니다. Claude의 `--output-format json` 처럼 진행을
  보내지 않는 형식은 한 줄로 알리고 끝나면 답을 보여 줍니다.
- 워커가 끝나면 상태와 종료 코드를 찍고 멈춥니다. 이미 끝난 워커도 볼 수 있습니다.
  `aw follow` 의 종료 코드는 `aw wait` 과 같이 성공이면 0, 실패하면 1입니다.
  Ctrl-C로 보기를 멈춰도 워커는 계속 돕니다.

`aw peek <이름>` 은 지금 무엇을 하는지 한 번 보여 주고, `aw watch <이름>` 은 그걸 몇 초마다 다시 그립니다
(Ctrl-C 로 멈춰도 워커는 계속 돕니다. 워커가 끝나면 스스로 멈춥니다). 이름을 빼면 실행 중인 워커 전부를 짧게 보여 줍니다.

```
$ aw peek review
review  running  3m12s  claude
  지금 실행 중: npm test -- auth   (41s)
  마지막 활동 : 5s 전
  최근 활동 (claude 대화 기록에서)
    Read     src/auth/login.ts
    Bash     npm test -- auth
    말       테스트 3개가 실패합니다. 원인을 보겠습니다.
  worktree    : 파일 4개 바뀜 (+120 -35, 새 파일 1개)   ~/proj/.aw-worktrees/review
```

| 항목 | 어디서 |
| --- | --- |
| 지금 실행 중 | 워커가 띄운 하위 프로세스 중 가장 최근 것. 에이전트는 명령을 새 세션이나 샌드박스로 떼어 띄워서(실측: claude, codex) 프로세스 그룹이 아니라 부모-자식 관계로 따라갑니다. MCP 서버나 kiro-cli 의 `acp-server.js` 같은 상주 도우미는 뺍니다. Linux 와 macOS(26.5) 에서 확인했습니다 |
| 마지막 활동 | 아래 신호 중 가장 최근 것과 그 출처: 출력, claude 대화 기록, codex 세션 파일, 새로 뜬 하위 명령, 작업 폴더에서 바뀐 파일 |
| 최근 활동 | 에이전트 출력을 읽을 수 있게 풉니다: claude `stream-json`, codex `--json`, agy·kiro-cli `--output-format stream-json`. agy·kiro-cli 는 몇 글자씩 조각으로 오는 답을 이어 붙여 말 한 줄로 보여 줍니다. 모르는 형식(텍스트, 빌드 로그)은 마지막 줄들을 그대로 보여 줍니다 |
| 예상 소요 | [지시문](#워커-지시문-brief)대로 에이전트가 적은 예상 소요 시간을 경과와 견줌. 넘기면 "예상보다 N 더 걸리는 중" |
| 생각 중 | claude(`stream-json`)는 지금까지 생각한 토큰 수, codex 는 추론 단계 수, kiro-cli 는 지금 이어지는 생각 글의 글자 수. 생각 내용이 숨겨져 있어도 양은 보입니다 |
| 조용함 | 출력, 새 명령, 파일 변경, 생각 신호가 모두 멈춘 지 `AW_QUIET` 초(기본 300)가 넘으면 알립니다 |
| worktree | `-w` 로 띄웠으면 지금까지 바뀐 파일 수 |
| 답 | 끝난 워커면 JSON 결과의 최종 답 한 줄. kiro-cli 는 마지막 말 (`finalText` 는 그 턴의 말을 진행 줄까지 구분 없이 이어 붙여서) |
| 주의 | kiro-cli 가 모델 거절로 도중에 멈췄거나 쓰기·명령을 거부당했으면 사유와 함께 (kiro 는 코드 0 이지만 aw 는 실패로 남김) |

**claude 를 `--output-format json` 으로 띄워도 보입니다.** 이 형식은 끝날 때 한 번에 나와서 도중엔 출력이
비어 있습니다. 대신 claude 는 도는 동안 `~/.claude/sessions/<pid>.json` 에 세션 ID 를 적고, 대화 기록
(`~/.claude/projects/…/<세션>.jsonl`)을 실시간으로 씁니다(실측, 2.1.280). `aw` 는 워커의 pid 로 그 기록을
찾으므로, 같은 폴더에서 claude 가 여럿 돌아도 헷갈리지 않습니다. `--profile` 로 띄웠으면 그 프로필의 기록을 봅니다.

devin 은 텍스트를 줄바꿈 없이 한 줄로 길게 쌓습니다(실측). 그래서 텍스트 출력은 긴 줄의 **끝**(가장 최근)을 보여 줍니다.
도중에 아무것도 안 내놓는 동안에는 지금 도는 명령만 보입니다.

에이전트는 한 번 보고 돌아오는 `aw peek` 을 씁니다. `aw follow` 와 `aw watch` 는 워커가 끝날 때까지
돌아오지 않으므로 사람이 직접 볼 때 씁니다.

에이전트가 기다리면서 사람에게 진행을 보여 줄 때는 `aw wait` 에 `--follow` 를 붙입니다.
Claude Code의 백그라운드 셸에서 다음 명령을 실행하면 작업 칸에 말과 도구 호출이 이어서 보입니다.

```sh
aw wait review --follow --idle 600
```

`--follow` 는 워커 이름을 하나만 받습니다. `aw follow` 처럼 최근 활동 6개부터 보여 주고,
`-n 0` 을 주면 새 활동만 보여 줍니다. 파일이나 파이프로 보내도 바로 출력합니다.
`--idle` 은 평소처럼 출력, 에이전트 기록, 새 명령과 파일 변경을 살핍니다.
종료 코드는 성공 0, 실패 1, `--timeout` 초과 2, `--idle` 동안 신호 없음 3입니다.
워커가 없거나 대기 중 기록이 삭제되거나 교체되면 코드 4로 끝납니다.
워커가 이미 끝났으면 남은 출력을 모두 보냅니다. 출력 파이프가 막히면 이 과정은 `--timeout`을 넘길 수 있습니다.
시간 초과, 조용함 알림이나 Ctrl-C로 기다리기를 끝내도 워커는 계속 돕니다.
백그라운드 셸이 `INT`를 무시하면 대기 명령에 `TERM`을 보내 중단합니다.
옵션과 이름이 겹치면 `--` 뒤에 이름을 씁니다. 이름이 `--follow`인 워커는 `aw wait -- --follow`로 기다립니다.
마지막 인자가 `--`이면 워커 이름으로 읽습니다. `aw wait ok --`는 `ok`와 `--`를 기다립니다.

### 조용할 때: 생각 중인가, 멈췄나

에이전트는 도구 없이 오래 생각하는 동안 아무것도 안 내놓기도 합니다. 같은 문제(머리로 계산)를 주고
생각하는 동안 밖에서 무엇이 보이는지 재 봤습니다.

| 에이전트 | 걸린 시간 | 생각하는 동안 보이는 것 |
| --- | --- | --- |
| claude (`stream-json`) | 90초 | 몇 초마다 `thinking_tokens` 줄 (지금까지 생각한 토큰 수) |
| codex | 50초 | 출력은 조용하지만 자기 세션 파일(`~/.codex/sessions/…`)에 추론 단계가 10~15초마다 |
| agy | 2분 47초 | 없음 (출력도 대화 저장 파일도 멈춤) |
| kiro-cli (v3 엔진) | 16초 | 생각 내용 조각(`agent_thought_chunk`)이 2~4초마다 출력에 |
| devin | 5분 56초 | 없음 (출력 0 바이트, 로그는 15초마다 도는 주기 작업뿐) |

devin 은 6분 가까이 아무것도 안 내놓다가 정답을 냈습니다. **조용하다고 멈춘 건 아닙니다.** devin 과 agy 는
밖에서 생각 중인지 멈췄는지 알 방법이 없습니다(읽기·쓰기 바이트나 CPU 도 주기 작업 때문에 늘 조금씩 움직여
가려낼 수 없었습니다). 그래서 `aw` 는 끊지 않고 알리기만 합니다.

```sh
aw wait job --idle 600          # 10분 동안 아무 신호가 없으면 코드 3 으로 돌아옴 (워커는 계속)
aw peek job                     # 무엇이 멈췄는지, 에이전트별로 조용한 게 정상인지 안내
AW_QUIET=120 aw peek            # 조용함 알림 기준을 2분으로
```

```
lv-d  running  6m12s  devin
  지금 실행 중: (하위 명령 없음. 에이전트가 생각하거나 답을 쓰는 중)
  마지막 활동 : 없음 (출력도 기록도 아직 없음)
  조용함      : 6m12s째 신호가 없습니다 (출력, 새 명령, 파일 변경, 생각)
                이 에이전트는 생각하는 동안 아무것도 내지 않아, 멈췄는지 밖에서는 알 수 없습니다.
                (실측: devin 6분, agy 3분 조용하다가 정답)
                더 기다리거나, 멈추려면 aw stop lv-d
```

스크립트에서는 코드 3 을 받아 멈추거나(`aw stop`), 더 기다리거나, `aw resume` 으로 재촉하는 걸 직접 정하면 됩니다.

## 에이전트 연동 (처음 설정)

`aw`는 에이전트를 설치해 주지 않습니다. 각 CLI를 설치·로그인한 뒤 `aw`로 감싸 쓰면 됩니다.
아래는 이 도구로 실제 돌려 본 다섯 가지입니다.

| | 설치 | 인증 | 프롬프트 | JSON 결과 필드 |
| --- | --- | --- | --- | --- |
| **agy** (Antigravity) | `curl -fsSL https://antigravity.google/cli/install.sh \| bash` | `agy` 최초 1회 → 브라우저 | `-p='...'` | `response`, `status` |
| **claude** (Claude Code) | `curl -fsSL https://claude.ai/install.sh \| bash` | `claude auth login` | `-p "..."` | `result`, `is_error` |
| **devin** | 공식 설치 프로그램 | `devin auth login` | `-p "..."` (바로 뒤) | 텍스트 |
| **codex** | `npm i -g @openai/codex` | ChatGPT 계정 또는 `CODEX_API_KEY` | `codex exec "..."` 또는 stdin `-` | JSONL(`--json`) |
| **kiro-cli** (Kiro) | Kiro 공식 설치 안내 (kiro.dev) | `kiro-cli login` | `kiro-cli chat "..."` (맨 끝) 또는 stdin | `finalText`, `status` (`stream-json`) |

무인 실행에 필요한 권한 옵션과 기본 모델(claude `claude-opus-5-5`@xhigh, codex `gpt-6.2-sol`@high, agy `gemini-helium`@high,
devin `swe-2-max`, kiro-cli `claude-opus-5.5`)은
`aw`가 **자동으로 붙입니다** ([기본 옵션](#기본-옵션-권한-우회-모델) 참고).

### agy — Antigravity CLI (Gemini)

```sh
curl -fsSL https://antigravity.google/cli/install.sh | bash   # ~/.local/bin/agy
agy                                                            # 최초 1회: 브라우저로 Google 로그인
agy models                                                     # gemini-helium-high 등 확인
```

설치 프로그램이 `~/.bashrc`와 `~/.bash_profile`에 PATH 줄을 덧붙입니다(zsh는 건드리지 않음).

```sh
aw run -n a1 -- agy --output-format stream-json -p='테스트를 추가해줘'
aw wait a1 && aw result a1 --field response
```

**기본 모델은 Gemini Helium 입니다.** 권장 기본 옵션을 쓰고 `--model` 과 `--effort` 를 모두 생략하면
aw 가 `--model gemini-helium --effort high` 를 붙입니다.

2026-12-19 성원님 결정으로 Gemini 4 Hydrogen 에서 후속 모델인 Helium 으로 바꿨습니다.
두 모델의 [입력 토큰과 출력 토큰 단가](https://9to5google.com/2026/12/18/gemini-helium/)는 각각 같습니다.
[Google 의 2026-12-18 발표](https://blog.google/innovation-and-ai/models-and-research/gemini-models/introducing-gemini-helium/)에 따르면
Helium 은 Hydrogen 의 최고 지능 점수와 같은 점수를 받았고 출력 토큰은 40% 넘게 적었습니다.

2026-12 에 작업 5종을 두 번씩 실행해 숨은 테스트로 채점했을 때 Hydrogen 과 Neon 은 high 에서 모두 만점이었습니다.
Hydrogen 이 Neon 보다 약 2배 빨랐고 Gemini 사용량은 절반쯤이었습니다. Helium 은 아직 같은 방식으로 측정하지 않았습니다.

**추론 수준을 지정하는 방법**은 모델 이름에 따라 다릅니다. `gemini-helium` 처럼 수준을 뺀 이름에는
`--effort` 로 low, medium, high, xhigh 중 하나를 줍니다.
`agy -p` 에서 `--model gemini-helium-high` 와 `--effort low` 를 함께 주면 두 수준이 부딪쳐 실패합니다.
`--model` 이나 `--effort` 중 하나라도 직접 주면 aw 는 모델 줄을 통째로 붙이지 않습니다.
기본값을 바꾸려면 `aw defaults set agy --model gemini-4-neon-high` 처럼 합니다. 판단이 무거운 일만 Neon 으로 올리려면
그 워커에 `--model gemini-4-neon --effort high` 를 줍니다.

**사용량과 한도**: agy 는 구독 한도를 출력에 남기지 않아서 `aw profile agy` 가 계정마다 `agy -p /usage` 로 직접
묻습니다(6초쯤, 계정들을 한꺼번에, `-q` 면 마지막으로 물은 것). 같은 계정을 쓰는 다른 컴퓨터·IDE 에서 쓴 양도
들어 있습니다. 계정이 여럿이면 [여러 계정](#여러-계정-aw-profile)처럼 계정 폴더로 나눕니다.

```
$ aw profile agy
agy 계정   (aw run --profile <이름> -- agy …   늘 쓸 계정: AW_AGY_PROFILE)
  --profile 없이 띄우면: default   (기본)
  계정 풀: 로그인된 계정 모두   (정하려면 aw profile pool agy <이름...>)
  * default            me@gmail.com                             Gemini 5시간 100%(2h57m 뒤 초기화) · 7일 31%, Claude·GPT 5시간 0% · 7일 0%, Argon 7일 1%  (방금 물음)
```

한도에 걸려 끝난 워커는 `aw wait`·`aw status` 가 알리고, 그 자리에서 사용량을 한 번 물어 언제 풀리는지 보입니다.
agy 는 이때 오류 출력에 `AGY_ERROR` 줄(`RESOURCE_EXHAUSTED`, 429)을 남기고 코드 3 으로 끝납니다(실측). 서버 용량
부족(`MODEL_CAPACITY_EXHAUSTED`)은 계정 한도가 아니라 알리지 않습니다.

```
quota-real: failed (종료 코드 3)
  한도: agy 가 한도에 걸린 것 같습니다 (오류 출력에 한도 문구).
        지금 사용량: Gemini 5시간 100%(2h56m 뒤 초기화) · 7일 31%, Claude·GPT 5시간 0% · 7일 0%, Argon 7일 1%
        풀린 뒤 같은 대화를 이으려면: aw resume quota-real -- '이어서 해줘'   (사용량: aw profile agy)
```

**`-p` 를 쓸 때 주의할 점**: `-p` 뒤에 오는 토큰이 무조건 프롬프트가 됩니다.
`agy -p --output-format json` 처럼 쓰면 `--output-format` 이 프롬프트가 되고 이렇게 실패합니다.

```
Error: -p took "--output-format" as its prompt, so the intended prompt was
left as an argument and ignored.
```

프롬프트를 `-p` 바로 뒤에 두거나 `-p='프롬프트'` 로 붙이세요.

**`-p` 를 빼면 표준 입력을 읽습니다.** 그래서 `aw` 의 `-f` 를 그대로 쓸 수 있고, 인자
크기 제한(127KB)도 피합니다. 379KB 파일로 확인했습니다.

```sh
aw run -n a2 -f spec.md -- agy --output-format stream-json
```

`-p` 와 표준 입력을 같이 주면 `-p` 가 이기고 표준 입력은 무시됩니다.

#### ACP 로 띄우기 (기본, `--no-acp` 로 끔)

agy 는 `agy acp` 로 [ACP(Agent Client Protocol)](https://agentclientprotocol.com) 서버로도 돕니다. 표준 입출력으로
JSON-RPC 를 주고받는 프로토콜이라, 한 번 실행하고 끝나는 `-p` 와 달리 한 프로세스에서 세션을 열고, 모델을 정하고,
프롬프트를 보내고, 도는 중에 메시지를 더 넣거나 끊을 수 있습니다. aw 는 agy 를 기본으로 이렇게 띄우고 그 클라이언트가
됩니다(`-p` 로 띄우려면 `--no-acp`, 늘: `AW_ACP=0`). 계정 폴더 옵션(`--gemini-dir`)이 `agy acp` 에만 공식으로 있는 것도
까닭입니다([여러 계정](#여러-계정-aw-profile)). 명령은 늘 쓰던 모양 그대로 적습니다.

```sh
aw run -n a1 -- agy --output-format stream-json -p='테스트를 추가해줘'   # ACP 로 띄움
aw say a1 -- '끝나면 README 도 고쳐줘'     # 같은 턴에 합쳐 반영
aw wait a1 && aw result a1 --field response
aw resume a1 -- '이어서 해줘'              # 이어서도 ACP. --no-acp 로 띄운 워커는 이어서도 -p
```

- **기록은 `agy … -p` 모양 그대로**이고(`cmd`, `args`), 띄울 때만 옮깁니다. 그래서 기본 옵션·지시문·`aw pick`·
  `aw resume` 이 그대로 됩니다. `-p`(없으면 `-f` 파일)는 첫 프롬프트, `--model`·`--effort` 는 `session/set_model`
  (`gemini-helium` 과 `high` 면 `gemini-helium-high`), `--effort` 만이면 설정 `thought_level`, `--mode` 는 설정
  `mode`, `--conversation` 은 `session/resume`, `--output-format` 은 뺍니다. `--dangerously-skip-permissions`·
  `--sandbox`·`--add-dir`·`--agent`·`--log-file` 은 `agy acp` 에 그대로 넘깁니다.
- **옮기지 못하면 `-p` 로 띄우고 알립니다:** 그 밖의 옵션(`--settings`, `--json-schema` 등), `--effort max`(ACP 의 수준은
  low·medium·high·xhigh), 그리고 `--dangerously-skip-permissions` 가 없을 때입니다. ACP 는 권한을 클라이언트에게 묻는데
  워커에는 답할 사람이 없어서입니다(기본 옵션이 이 옵션을 붙입니다).
- **성패:** agy 는 입력이 닫히면 늘 코드 0 으로 끝납니다(실측). 그래서 마지막 프롬프트 응답의 `stopReason` 으로 정합니다.
  `end_turn` 이면 0, 그 밖(`refusal`, `max_tokens`, 취소)이나 오류 응답, 판정 없이 끝나면 1 입니다. 오류 문구는 오류
  출력에 `aw acp:` 로 남아(`aw errs`) 한도 알림과 `aw pick` 의 모델 거부 재시도가 그대로 알아봅니다. 사유는 `meta` 의
  `acp_result` 와 `aw result --field stopReason` 에 있고, `--field status` 는 `-p` 처럼 `SUCCESS`·`ERROR` 입니다.
- **출력**은 ACP 사건(`session/update`)입니다. `aw peek` 이 도구 호출·답·생각(`agent_thought_chunk`, `-p` 에는 없음)을
  풀어 보여 주고, `--field response` 는 마지막 턴의 답 조각을 이어 붙인 것입니다.
- **이어하기:** `session/resume` 은 앞 대화를 다시 흘리지 않고 잇습니다. 이은 세션은 모델·수준이 agy 기본값(Gemini 4
  Neon High)으로 돌아가서 aw 가 매번 다시 정합니다(실측). `-p` 로 돈 워커의 대화 ID 로도 이어지니(실측) `-p` 워커를
  `aw resume <이름> --acp` 로 이을 수 있고, ACP 로 돈 워커를 `--no-acp` 로(`-p --conversation`) 이을 수도 있습니다.
- **사용량:** ACP 에는 `/usage` 가 없어서 `aw profile agy` 와 한도 알림은 여전히 `agy -p /usage` 로 묻습니다(일을
  시키는 게 아니라 한 번 묻는 것).
- 클라이언트는 POSIX sh 입니다(워커 폴더의 `acp.sh`). 요청 id 는 `aw-init`, `aw-new`, `aw-p1` 처럼 문자열로 붙이고,
  1초마다 `out` 을 읽어 응답을 확인합니다. 실측 1.5.12, 2026-11.

**`--output-format stream-json` 을 권합니다.** 도중 사건(도구 호출, 단계)이 한 줄씩 쌓여 `aw peek` 과
`aw logs -f` 로 진행이 보입니다. 마지막 줄이 아래 `json` 결과와 같은 내용이라 `--field` 는 똑같이 됩니다.
`--output-format json` 은 끝날 때 한 번에 나와서 도중엔 출력이 없습니다. 그 결과의 실제 모양:

```json
{"conversation_id":"1553b767-...","status":"SUCCESS","response":"4\n",
 "duration_seconds":1.99,"num_turns":1,
 "usage":{"input_tokens":11894,"output_tokens":161,"thinking_tokens":160,
          "cache_read_tokens":0,"total_tokens":12055}}
```

| 꺼낼 값 | 명령 |
| --- | --- |
| 응답 본문 | `aw result <이름> --field response` |
| 성공 여부 | `aw result <이름> --field status` (`SUCCESS`) |
| 이어가기용 ID | `aw result <이름> --field conversation_id` → `agy --conversation <id>` |

지원 플래그: `-p/--print/--prompt`, `--output-format text|json|stream-json`,
`--input-format text|stream-json`, `--model`, `--effort low|medium|high`,
`--dangerously-skip-permissions`, `--print-timeout`, `--json-schema`,
`--continue`, `--conversation <id>`. 종료 코드는 `0` 성공, `1` 오류, `2` 스트리밍 입력 미지원.

### claude — Claude Code

```sh
curl -fsSL https://claude.ai/install.sh | bash
claude auth login
```

```sh
aw run -n c1 -- claude -p --output-format stream-json --verbose "테스트를 추가해줘"
aw wait c1 && aw result c1 --field result      # 성공 여부: --field is_error (true/false)
```

`stream-json` 은 `-p` 와 같이 쓸 때 `--verbose` 가 필요합니다. `aw follow` 는 도구 호출 사이의
말이 완성될 때마다 보여 줍니다. 도중 사건이 쌓여 `aw peek`, `aw logs -f` 로
진행이 보이고, 끝난 뒤 `--field` 는 `json` 과 똑같이 됩니다. `--output-format json` 도 됩니다. 끝날 때까지
출력이 비지만 `aw peek` 은 claude 의 대화 기록에서 진행을 읽습니다.

계정이 여러 개면 [여러 계정](#여러-계정-aw-profile)을 보세요. [claude-profiles](https://github.com/shaichoi/claude-profiles)와
같은 폴더 구조라 그쪽에서 만든 계정도 그대로 씁니다.

```sh
aw run -n c2 --profile work-sub -- claude -p "작업"     # 이번만 ~/.claude-profiles/work-sub 로
export AW_CLAUDE_PROFILE=work-sub                        # 셸 설정에 두면 claude 워커는 늘 그 프로필로
aw run -n c3 --profile default -- claude -p "작업"      # 이번만 기본 계정(~/.claude)으로
```

- 고르는 순서는 `--profile` → `AW_CLAUDE_PROFILE` → 셸의 `CLAUDE_CONFIG_DIR` 입니다. `AW_CLAUDE_PROFILE` 은 claude 워커에만
  붙고(`aw pick` 이 claude 를 고른 때 포함), 다른 에이전트에는 붙지 않습니다. 띄울 때 어디서 온 프로필인지 알려 줍니다.
- `claude-use 이름` 으로 바꾼 셸에서 띄우면 그 계정으로 돌고, aw 가 프로필 이름을 기록해 `aw peek`(대화 기록)과
  `aw resume`(세션)이 그 프로필을 봅니다.
- `--profile default` 는 셸이 `claude-use` 상태여도 `CLAUDE_CONFIG_DIR` 을 지워 기본 계정으로 돌립니다(`claude-with default` 와 같음).
- `aw resume` 은 지금 셸의 설정과 상관없이 원래 워커의 프로필로 잇습니다. 프로필 없이 띄운 워커는 기본 계정으로 잇습니다.
- 프로필 폴더가 없으면 띄우지 않고 만드는 법(`aw profile add claude <이름>`)을 알려 줍니다.

### devin

```sh
devin auth status        # 로그인 확인
devin models list        # 모델 목록
```

```sh
aw run -n d1 -- devin -p "테스트를 추가해줘"
```

**모델**: `--model` 을 안 주면 기본 옵션이 `--model swe-2-max` 를 붙입니다. SWE-2 는 `swe-2-medium`,
`swe-2-high`, `swe-2-max` 가 있고, `swe-2` 만 주면 high 로 돕니다(실측: devin 세션 기록). 기본값을 바꾸려면
`aw defaults set devin --model swe-2-high` 처럼 합니다.

네 가지를 조심하세요.

**`which` 실행 파일이 있어야 합니다.** devin 의 exec 는 쓸 셸을 외부 `which` 로 찾습니다. `which` 가 셸 내장으로만
있으면(Arch 에 `which` 패키지가 없을 때 등) bash 가 있어도 명령을 하나도 못 돌리고 이렇게 답합니다.

```
The configured default shell 'bash' is not available on this machine. Set `shell_flavor` explicitly, or change the configured default shell.
```

zsh·fish·powershell 도 "not available" 이고, devin 은 **코드 0** 으로 끝나며 `devin doctor` 는 통과합니다. aw 를 거치지
않아도, 터미널이 있어도, PATH 를 줄여도 같았습니다. exec 순간을 추적해 보니 PATH 의 모든 디렉터리에서 `which`
실행이 "파일 없음" 이었고, PATH 에 `which` 를 두자 바로 됐습니다(devin 3000.10.31~3000.11.3, 같은 버전을 쓰는 `which`
있는 WSL 에서는 정상). Arch 는 필수 메타패키지 `base` 에 `which` 가 없고 `base-devel` 을 깔 때 의존성으로 들어와서, zsh(내장 `which`)만
쓰면 없는 줄 모르고 지나가기 쉽습니다. 해결은 `sudo pacman -S which`(Debian/Ubuntu 는 `debianutils` 에 있음)입니다. 설치할 수 없으면
`command -v` 로 경로를 내는 몇 줄짜리 `which` 스크립트를 PATH 에 둬도 됩니다. `aw run` 과 `aw setup` 이 없으면 알려 줍니다.

**프롬프트는 `-p` 바로 뒤에 와야 합니다.** 사이에 다른 옵션이 끼면 이렇게 실패합니다.

```
error: the argument '--print [<PROMPT>]' cannot be used with '[PATH]...'
```

**`-p` 를 빼먹으면 조용히 아무 일도 안 합니다.** `-p` 없이 돌리면 대화형 세션으로
들어가는데, 워커의 표준 입력은 `/dev/null` 이라 곧바로 **종료 코드 0** 으로 끝납니다.
`aw list` 에는 `done` 으로 보이지만 실제로 한 일은 없습니다. 무인 실행에서는 `-p` 가
필수입니다.

**작업 공간 신뢰 검사를 통과해야 합니다.** 신뢰 등록이 안 된 디렉터리에서 `-p` 로
돌리면 `Refusing to run in an untrusted workspace` 와 함께 **종료 코드 1** 로 실패합니다.
`aw wait` 가 잡아내니 조용히 넘어가지는 않습니다.

기본 옵션을 켜 두면 `--respect-workspace-trust false` 가 자동으로 붙어 통과합니다.
`-w` 로 worktree 를 쓸 거라면 사실상 필수입니다 — worktree 는 `aw run` 이 실행하는
순간 새로 만드는 경로라, "미리 한 번 대화형으로 실행해 신뢰 등록" 자체가 불가능합니다.

기본 옵션을 안 쓴다면 그 디렉터리에서 `devin` 을 한 번 직접 실행해 등록하세요.
설정 진단은 `devin doctor`.

**표준 입력은 받지 않습니다.** 파일로 프롬프트를 넣으려면 `aw` 의 `-f` 가 아니라
devin 자신의 `--prompt-file` 을 쓰세요.

```sh
aw run -n d2 -- devin -p --prompt-file spec.md
```

SWE-2 의 컨텍스트는 262K 입니다. `--model` 로 Claude·GPT·Gemini 를 쓰면 1M 이므로 한도 경고를 함께 조정하세요.

```sh
aw run -n g1 --max-input-tokens 1000000 -- devin -p "설계를 검토해줘" --model gemini-3-8-flash-high
```

#### devin 도 ACP 로 (기본, `--no-acp` 로 끔)

devin 도 `devin acp` 로 ACP 서버가 됩니다. aw 는 agy 처럼 기본으로 옮겨 띄웁니다(`-p` 로: `--no-acp`, 늘: `AW_ACP=0`).
`devin -p` 는 세션 ID 를 남기지 않아 `aw resume` 이 `-c`(그 디렉터리의 가장 최근 대화)로 이었는데, ACP 로 띄우면 세션 ID 가
남아 그 세션으로 잇고, 도는 중에 [`aw say`](#도는-중에-메시지-넣기-aw-say)로 메시지를 넣을 수 있습니다.

```sh
aw run -n d4 -- devin -p "테스트를 추가해줘"         # ACP 로 띄움. 기본 옵션이 --permission-mode dangerous 등을 붙임
aw say d4 -- '끝나면 README 도'                       # 같은 턴에 합쳐 반영
aw resume d4 -- '이어서'                              # session/load 로 그 세션을 이음 (이어서도 ACP)
```

- `-p`(없으면 `--prompt-file`, `-f`)는 첫 프롬프트, `--model` 은 `devin acp --model`, `--permission-mode dangerous` 는
  설정 `mode=bypass`(devin acp 에는 권한 우회 플래그가 없고 이 모드가 있음, 실측), `-r <ID>` 는 `session/load` 입니다.
  `--respect-workspace-trust` 는 뺍니다. devin 에는 `session/resume` 이 없어서, `session/load` 가 앞 대화를 다시 흘린 뒤
  잇습니다. aw 는 다시 흘린 답을 이번 답에 섞지 않습니다.
- dangerous 가 아닌 권한 모드(답할 사람이 없음), `-c`, 그 밖의 옵션이 있으면 알리고 `-p` 로 띄웁니다.
- 성패는 agy 처럼 마지막 프롬프트 응답의 `stopReason` 입니다(입력을 닫으면 늘 코드 0, 실측). 오류 출력(`aw errs`)에는
  devin 의 INFO 로그가 함께 쌓입니다.
- 실측 3000.11.3, 2026-12: 실행, `aw say`(같은 턴에 합침), `--interrupt`, `aw resume`(session/load).

### codex — OpenAI Codex CLI

```sh
npm install -g @openai/codex
codex          # 최초 1회 로그인 (또는 CODEX_API_KEY 환경변수)
```

`codex exec`가 비대화형 모드이고, **프롬프트를 stdin 으로 받을 수 있습니다**(`-`).
`claude`, `agy` 와 마찬가지로 `aw` 의 `-f` 를 그대로 쓸 수 있습니다.

```sh
aw run -n x1 -- codex exec --json "테스트를 추가해줘"
aw run -n x2 -f spec.md -- codex exec --json -     # 큰 프롬프트도 문제없음
```

출력은 JSONL(줄마다 JSON 이벤트)입니다. `aw result x1 --field text` 가 마지막 메시지(최종 답)를 꺼냅니다.

승인 요청을 codex 의 자동 검토에 맡기는 auto 모드(`--approve-for-me`, codex-cli 0.159)도 그대로 주면 됩니다.
기본 옵션의 `--sandbox workspace-write` 줄만 빠지고 모델 줄은 붙습니다. 이어하기도 이 옵션을 `resume` 앞에 둡니다.

```sh
aw run -n x3 --profile pool -- codex exec --json --approve-for-me "작업"
```

계정이 여러 개면 `aw run --profile <이름> -- codex …` 로 고릅니다(`CODEX_HOME` 을 그 계정 폴더로,
[여러 계정](#여러-계정-aw-profile)). codex 자신의 `--profile`(`--` 뒤, 설정 묶음 `<이름>.config.toml`)과는 다른 것입니다.

#### Codex app-server로 띄우기

`--app-server`를 주면 aw가 `codex exec --json` 인자를 `codex app-server`로 옮겨 표준 입출력으로 통신합니다.

```sh
aw run --app-server -n x4 -- codex exec --json '작업'
aw say x4 -- '도는 턴에서 이 내용도 반영해 줘'
aw say x4 --interrupt -- '지금 턴을 끊고 이 요청부터 해 줘'
aw wait x4 && aw result x4 --field text
aw resume x4 -- '같은 대화에서 이어서 해 줘'
```

기본은 `exec` 입니다. 늘 켜려면 `AW_APP_SERVER=1`, 한 번만 끄려면 `--no-app-server`를 줍니다. app-server 워커를
`aw resume`으로 이을 때도 app-server를 씁니다. `aw resume <이름> --no-app-server -- '작업'`으로 `exec`를 선택할 수 있습니다.

app-server는 워커 폴더의 `live` 파일에 `out` 의 사건과 답 조각을 들어온 순서대로 함께 기록합니다.
답 조각은 `type` 이 `item.delta` 인 사건입니다. `item.id` 는 완성된 말과 같고 `item.delta` 필드에
새 글이 담깁니다. `aw follow` 와 `aw wait --follow` 가 이 파일을 읽습니다. `aw logs` 와 `aw result` 가 읽는 `out` 에는
기존과 같이 완성된 말이 남습니다. 명령은 시작과 끝만 남기고 명령 출력 조각은 저장하지 않습니다.
`live` 에 쓰지 못하면 `err` 에 경고를 한 줄 남기고 워커는 계속 실행합니다.
두 명령 모두 `live` 에서 빠진 답을 `out` 의 완성된 말로 보완합니다.

aw의 `--profile`, `CODEX_HOME`, Codex의 모델과 추론 수준, 샌드박스 기본 옵션이 적용됩니다.
Codex 자체의 `--profile`, `--approve-for-me`, `--output-last-message`처럼 옮길 수 없는 인자가 있으면 원래 `exec` 명령으로
띄웁니다. `--app-server`를 직접 줬을 때만 그 이유를 표시합니다.

### kiro-cli — Kiro CLI

```sh
kiro-cli login                  # 최초 1회
kiro-cli chat --list-models     # claude-opus-5.5 등 확인
```

```sh
aw run -n k1 -- kiro-cli chat --output-format stream-json "테스트를 추가해줘"
aw run -n k2 -f spec.md -- kiro-cli chat --output-format stream-json     # 프롬프트 인자 생략
aw wait k1 && aw result k1 --field finalText
```

`--output-format stream-json` 은 사람 입력을 기다리지 않는 모드(`--no-interactive`)를 겸합니다. 도중 사건
(도구 호출, 답 조각)이 한 줄씩 쌓여 `aw peek` 으로 보이고, 마지막 줄에 `finalText` 와 `status`(`success`)가
있습니다. 답은 몇 글자짜리 조각으로 나눠 오는데, `aw peek` 은 이어 붙여 말 한 줄로 보여 주고 예상 소요 시간도 읽습니다.
`finalText` 는 그 턴의 말을 구분 없이 다 이어 붙인 것이라, 진행 줄을 남긴 작업이면 앞에 진행이 붙어 있습니다.

실측(2.24.1)으로 확인한 주의할 점 넷:

- **모델**: 기본 엔진(v2)은 `--model` 을 무시합니다. `failed to set model 'claude-opus-5.5': Method not found`
  경고를 남기고 Auto 로 돕니다. `--agent-engine v3` 에서는 따릅니다. 그래서 기본 옵션은 모델과 엔진을
  **따로** 붙입니다. `--model` 만 직접 줘도 엔진 줄은 붙고, 엔진을 직접 고르면(`--agent-engine v2`, `--v2`)
  엔진 줄이 빠집니다. `--v2` 와 `--agent-engine` 을 같이 주면 kiro-cli 가 오류를 내서 둘을 같은 옵션으로 봅니다.
- **권한**: `--trust-all-tools`(`-a`) 가 없으면 파일 쓰기·명령이 거부되는데도 **코드 0** 으로 끝나고
  `finalText` 에만 못 했다고 적힙니다(오류 출력에는 `[denied] tool permission approval is not supported …`).
  기본 옵션을 켜 두면 붙습니다. `-a` 와 같이 주면 오류라 같은 옵션으로 봅니다.
- **프롬프트**는 `chat` 뒤 맨 끝 인자로 둡니다. `aw resume` 이 `chat --resume-id <sessionId>` 를 붙이고 맨 끝을 갈아 끼웁니다.
  v3 는 v2 로 시작한 세션도 이어받아서, 중간에 엔진이 바뀌어도 이어집니다.
- **거절**: 모델이 거절하면 도중에 멈추고도 마지막 `runFinished` 에 `status: success`, `stopReason: end_turn` 을 적고
  **코드 0** 으로 끝납니다. 답은 `The selected model cannot continue this conversation…` 뿐이고, 거절 사유는 턴 끝 사건의
  `stopReason: content_filtered` 와 `stopDetails.refusal.category` 에만 남습니다. `aw peek` 이 `주의` 줄로 사유와 함께
  알려 줍니다. 생각 과정을 적어 달라는 프롬프트는 생각 빼내기(`REASONING_EXTRACTION`)로 거절당했습니다(Opus 5.5,
  Opus 5 모두). 그래서 [지시문](#워커-지시문-brief)에서도 그런 문장을 뺐습니다.
- **코드 0 인 실패는 aw 가 실패로**: 위의 거절과 권한 거부는 kiro-cli 가 코드 0 으로 끝나도 aw 가 **코드 1**(`failed`)로
  남기고, `meta` 에 원래 코드(`agent_exit=0`)와 사유(`fail_reason=model_refused` / `tools_denied`)를 적습니다.
  오류로 끝나도 코드 0 인 경우(`Error: Internal error (code -32603): … bearer token … is invalid`, 실측 2.24.1: 로그인
  토큰이 풀렸을 때)도 실패로 남기고 사유는 `agent_error` 입니다. 그때는 `kiro-cli login` 으로 다시 로그인합니다.
  `aw wait`·`aw status` 가 사유를 보여 줍니다. 확실한 신호만 봅니다. 도구 호출의 `failed`(테스트 실패, 없는 파일 읽기 등)는
  작업 도중의 정상 과정이라 보지 않고, 답으로만 "못 했다" 고 한 경우도 코드로는 잡히지 않습니다.

생각하는 동안에도 생각 내용 조각이 몇 초마다 출력에 흘러서 `aw peek` 에 `생각 중: 약 N자째` 로 보입니다.

> claude·agy·devin·codex 는 379KB 파일 입력까지, kiro-cli 는 파일 쓰기·이어하기·모델 적용·7분짜리 작업의 중간 진행까지
> 실제로 돌려 확인했습니다. macOS 26.5 에서도 kiro-cli 워커의 실행·진행 보기·이어하기·멈추기를 확인했습니다.

### 워커로 쓸 수 없는 것

**GUI 기반 도구(Antigravity IDE, Cursor 등)는 안 됩니다.** VS Code 계열의 CLI 는 창을 여는
용도라 헤드리스로 돌지 않습니다. 같은 모델을 쓰고 싶으면 그 모델을 지원하는 CLI 에이전트를
쓰세요 — 예를 들어 Gemini 는 `agy` 나 `devin --model gemini-...` 로 돌립니다.

### 대화 이어하기

에이전트들은 대화를 이어갈 수 있게 세션 ID 를 내놓습니다. 이름이 제각각이라
(`session_id` / `conversation_id` / `thread_id` / `sessionId`) `aw` 가 끝난 워커의 출력에서
찾아 `meta` 에 적어 둡니다. `aw status` 에서 볼 수 있고 `aw list --json` 에도
`session` 으로 나옵니다.

```sh
aw run -n job -- agy --output-format stream-json -p='설계를 검토해줘'
aw wait job
aw resume job -- '방금 지적한 것 중 첫 번째를 고쳐줘'     # → job-r1
aw resume job-r1 -- '테스트도 추가해줘'                   # → job-r2
```

원래 명령을 그대로 물려받고 프롬프트만 갈아 끼웁니다. 실행할 명령을 화면에
찍어 주니 무엇이 붙었는지 바로 보입니다. 새 이름은 `<원래이름>-r1`, `-r2` 로
붙고 `-n` 으로 바꿀 수 있습니다. 작업 디렉터리와 `--profile` 도 물려받습니다. 프로필 없이 띄운 claude 워커는
지금 셸의 `AW_CLAUDE_PROFILE`·`claude-use` 와 상관없이 기본 계정으로 잇습니다(다른 계정으로는 세션을 못 찾음).

**모델·추론 수준도 원래 워커의 것을 그대로 씁니다.** 캐시는 모델마다 따로라서, 그사이 `aw defaults` 를 바꿨다고
다른 모델로 이으면 앞 대화를 통째로 다시 읽힙니다. 그래서 원래 워커가 실제로 넘긴 인자(`args`)에서 모델·수준을
읽어 그대로 넘기고, 기본 옵션의 모델·수준 줄은 붙이지 않습니다. codex 는 수준이 설정 파일(`model_reasoning_effort`)
에서 와서 인자에 안 남으니 세션 파일의 `turn_context` 에서 읽어 `-c model_reasoning_effort=…` 로 넘깁니다.
지금 기본값과 다르면 한 줄 알리고, 일부러 바꾸려면 `--model`·`--effort` 를 줍니다.

```
이어하기: review → review-r1  (세션 01a102cc-…)
  모델·수준: 원래 워커 그대로 gpt-6-sol · high   (지금 기본값은 gpt-6.2-sol · high)
             기본값으로 바꿔 이으려면 --model gpt-6.2-sol --effort high. 모델이 바뀌면 캐시를 못 씁니다
```

**같은 세션은 한 번에 한 워커만 씁니다.** 그 세션을 쓰는 워커가 아직 돌면 `aw resume` 이 거절합니다(두 워커가 같은
대화에 번갈아 쓰면 기록이 엉킴). 끝난 뒤 잇거나, 나란히 돌리려면 `--fork` 로 갈래를 만듭니다.

**갈래 (`--fork`)** 는 원래 세션을 그대로 두고, 앞 대화를 가진 새 세션으로 잇습니다(`<원래이름>-f1`, `-f2`).
저장소를 훑은 워커 하나를 바탕으로 비슷한 일 여럿을 나란히 맡길 때 씁니다. claude(`--fork-session`)와
codex(`codex exec fork`)만 됩니다. claude 갈래는 첫 요청에서 앞 문맥을 캐시로 다 읽었고, codex 갈래는 같은 때
이어하기가 99% 를 읽은 것과 달리 시스템 프롬프트쯤(75%)만 읽었습니다(각 1번 잼). codex 는 캐시를 스레드마다
나누는 것으로 보입니다.

| 에이전트 | 이어하기 | 갈래 | 비고 |
| --- | --- | --- | --- |
| `claude` | `--resume <session_id>` | `--fork-session` | |
| `agy` | `--conversation <conversation_id>` | 없음 | |
| `codex` | `codex exec resume <thread_id>` | `codex exec fork <thread_id>` | 이 서브명령은 프롬프트 뒤 옵션과 `--sandbox`·`--approve-for-me` 를 안 받아, 기본 옵션과 원래 워커의 샌드박스·승인 옵션을 `resume`·`fork` 앞(`exec` 의 옵션 자리)에 붙입니다. 모델·수준은 그 뒤 `--model`·`-c` 로 |
| `devin` | `-c` | 없음 | 텍스트만 내놓아 세션 ID 를 못 뽑습니다. 아래 참고 |
| `kiro-cli` | `kiro-cli chat --resume-id <sessionId>` | 없음 | `chat` 으로 시작한 워커만 |

**`devin` 은 정확하지 않습니다.** 세션 ID 를 비대화형으로 얻을 길이 없어
`-c`(그 디렉터리의 **가장 최근** 대화)로 이어갑니다. 같은 디렉터리에 devin
워커가 여럿이면 엉뚱한 대화를 집을 수 있어서, 그럴 때 `aw` 가 경고를 냅니다.

**claude, codex, kiro-cli 는 프롬프트를 맨 끝 인자로 두세요.** 이어할 때 맨 끝을
프롬프트로 보고 걷어냅니다. `claude -p "프롬프트" --output-format stream-json --verbose` 처럼
가운데 두면 엉뚱한 걸 걷어냅니다. `-f` 로 넣었다면 걷어낼 게 없으니 그대로입니다.

`-e` 로 준 환경변수는 이어지지 않습니다. 필요하면 `aw resume` 에 다시 주세요.

#### 이을까, 새로 띄울까

이으면 앞 워커가 읽은 파일과 결정을 다시 모으지 않아도 되고, 앞 대화는 캐시로 읽혀 쌉니다. 다만 요청마다 앞 대화
전체를 다시 읽고(캐시라도 값의 10%), 캐시가 식은 뒤에는 그 전체를 새로 씁니다. 이 컴퓨터의 claude·codex 기록으로
잰 것입니다 (2026-10).

| 잰 것 | 결과 |
| --- | --- |
| codex 를 2분 뒤 이음 | 요청 13번·3분 45초에 걸쳐 쌓은 문맥 7.5만 토큰을 첫 요청에서 99.8% 캐시로 읽고, 다음 일을 요청 3번·57초에 끝냄 |
| claude (1시간짜리 캐시) | 앞 요청과 60분 안이면 캐시 적중 중앙값 100% (표본 2천여 개), 1~2시간 7%, 2~24시간 6%. 1시간짜리 캐시 쓰기는 입력값의 2배, 읽기는 10% |
| codex | 30분 안 99.8~99.9% (표본 51), 4시간·14시간 뒤 18~21% (시스템 프롬프트쯤). 30분~4시간은 못 잼 |
| codex 압축 | 21~24만 토큰에서 압축된 세 번 모두 그 직후 적중 0% |
| 모델이 바뀜 | 캐시는 모델마다 따로라 다시 읽음. 추론 수준만 바꿨을 때는 재 보지 못함 |
| 게이트웨이 | `aw gateway` 로 돈 claude 워커는 토큰 수를 0 으로 내서 모름 |

그래서 이런 기준을 권합니다(`aw help resume`, 에이전트용 스킬에도 같은 기준이 있습니다).

- **잇는 게 나음**: 같은 저장소·같은 기능 근처의 다음 일(리뷰 반영, 다음 단계, 테스트 추가), 같은 모델·수준,
  캐시가 살아 있음(claude 1시간, codex 30분 안), 문맥이 크지 않음.
- **새로 띄우는 게 나음**: 상관없는 일, 독립 검토·두 번째 의견(앞 판단에 끌려감), 캐시가 식었고 문맥이 큰 대화,
  그사이 파일이 많이 바뀐 경우(그래도 이으면 바뀐 것을 프롬프트에 적어 줌).

`aw resume --list` 가 그 판단에 쓸 것을 보여 줍니다. 세션마다 마지막 워커 하나씩, 최근에 끝난 순입니다.
비슷한 작업인지는 aw 가 판단하지 않고, 부르는 쪽(사람이나 에이전트)이 작업 첫 줄과 결과를 보고 고릅니다.

```
$ aw resume --list -d .
이어할 만한 워커 (세션마다 마지막 워커, 최근에 끝난 순. 언제 이을지: aw help resume)

review-r1   codex · gpt-6.2-sol · high
    끝난 지 8m12s · 캐시 살아 있을 것 (약 21분 남음) · 문맥 91K (창의 35%) · 지금 기본값과 같음
    ~/work/app · 지적한 것 중 첫 번째를 고쳐줘

impl   claude · claude-opus-5-5 · xhigh
    끝난 지 2h5m · 캐시 식었을 것 · 문맥 140K · 지금 기본값과 같음
    ~/work/app/.aw-worktrees/impl · 로그인 흐름을 새 API 로 옮겨 줘
```

- **캐시**: claude 는 워커 출력의 캐시 쓰기 종류(1시간·5분)로, codex 는 위 실측 시간으로 셉니다. 그 밖과 게이트웨이는 `모름`.
- **문맥**: 마지막 요청의 토큰 수. 이으면 요청마다 이만큼을 다시 읽습니다. codex 는 창의 %, kiro-cli 는 %만 나옵니다.
- **기본값과**: 원래 모델·수준이 지금 기본 옵션과 같은지. 둘 다 아는 칸만 견줍니다.
- 그 세션을 쓰는 워커가 돌고 있으면 `도는 중: <이름>` 이 붙습니다. `--json` 은 같은 내용을 기계가 읽는 꼴로 냅니다.

**여러 줄 프롬프트도 그대로 넘어갑니다.** aw 0.22.1 까지는 이어하기가 인자를 줄 단위로 다뤄서, 여러 줄 프롬프트가
줄마다 다른 인자로 쪼개졌습니다. claude 는 그중 첫 줄만 프롬프트로 받았고, 그 워커를 또 이으면 앞 프롬프트
조각까지 남아 새 지시 대신 옛 첫 줄을 받았습니다(실측). 0.22.2 부터는 인자를 따옴표로 감싼 그대로(`args.orig`)
남기고 읽습니다. 그 전에 남은 기록(`cmd.orig` 뿐)을 이으면 옵션과 그 값만 남기고 쪼개진 프롬프트 조각을
걷어내며, 몇 줄을 걷었는지 알려 줍니다.

### 프롬프트가 클 때

프롬프트를 명령 인자로 넘기는 방식(`agy -p "$(cat spec.md)"`)에는 **운영체제 한계**가 있습니다.
리눅스는 인자 **하나**의 크기를 128KB(`MAX_ARG_STRLEN`, 32 × 페이지 크기)로 제한합니다.
직접 재 보면 127KB 까지는 통과하고 128KB 부터 `argument list too long` 으로 실패합니다.
이건 셸이 `aw` 를 실행하기도 전에 거부하는 것이라 `aw` 가 대신 처리해 줄 수 없습니다.

| 프롬프트 크기 | 방법 |
| --- | --- |
| ~127KB 이하 | `-- agy -p="$(cat spec.md)"` 그대로 (특수문자까지 그대로 전달됩니다) |
| 그보다 크면 | 아래 파일 입력을 쓰세요. 크기 제한이 없습니다. |

파일로 프롬프트를 넣는 법은 에이전트마다 다릅니다. 넷은 표준 입력(`-f`)을 받고,
`devin` 만 자기 옵션을 씁니다.

| 에이전트 | 명령 |
| --- | --- |
| `claude` | `aw run -f spec.md -- claude -p --output-format stream-json --verbose` (프롬프트 인자 생략) |
| `agy` | `aw run -f spec.md -- agy --output-format stream-json` (`-p` 빼기) |
| `codex` | `aw run -f spec.md -- codex exec --json -` |
| `devin` | `aw run -- devin -p --prompt-file spec.md` (표준 입력 안 받음) |
| `kiro-cli` | `aw run -f spec.md -- kiro-cli chat --output-format stream-json` (프롬프트 인자 생략) |

큰 사양서는 파일로 두고 에이전트가 자기 도구로 읽게 하는 편이 토큰 면에서도 낫습니다.
필요한 부분만 읽기 때문입니다.

## 에이전트가 aw 를 쓰게 하기 (스킬)

[`skills/agent-worker/SKILL.md`](skills/agent-worker/SKILL.md) 는 [Agent Skills](https://agentskills.io/specification)
표준 형식의 스킬입니다. 설치해 두면 Claude Code, Codex, Hermes 같은 에이전트가 "codex 한테 리뷰시켜",
"gemini 로 두 번째 의견 받아 줘" 같은 요청에 스스로 `aw` 로 워커를 띄우고, 기다리고, 결과를 가져옵니다.
에이전트별 호출법, 파일을 고치는 작업은 `-w` 로 떼어 놓기, 워커 출력은 지시가 아니라 데이터로 다루기,
몇 시간짜리 작업을 셸 도구의 시간 제한(Claude Code 는 기본 120초)에 걸리지 않고 맡기는 법 같은
규칙이 들어 있고, 자세한 건 `aw help` 로 넘깁니다.

스킬은 에이전트가 읽고 따르는 지시문이라 **묻지 않고 넣지 않습니다.** `install.sh` 는 에이전트마다 묻고
(기본 아니오, [옵션](#설치)으로 미리 고를 수도 있음), 나중에 보거나 바꾸려면 `aw skill` 을 씁니다.

```
$ aw skill
에이전트 스킬: agent-worker (aw 0.8.0)

  에이전트  설치  상태     위치
  claude    있음  최신     ~/.claude/skills/agent-worker
  codex     있음  최신     ~/.agents/skills/agent-worker
  devin     있음  최신     ~/.agents/skills/agent-worker
  agy       있음  없음     ~/.gemini/config/skills/agent-worker
  hermes    없음  없음     ~/.hermes/skills/agent-worker

$ aw skill install agy          # 하나만 넣기 (이름을 빼면 있는 에이전트 전부)
$ aw skill install --ask        # 있는 에이전트마다 물어보며 넣기
$ aw skill update               # aw 를 올린 뒤, 이미 넣은 스킬만 새 버전으로
$ aw skill remove codex         # 빼기 (이름을 빼면 aw 가 넣은 것 전부)
$ aw skill show                 # 내용 보기
```

상태는 `최신` / `옛 버전`(aw 를 올린 뒤 다시 안 넣음) / `없음` / `남의 것`(같은 이름의 다른 스킬) 입니다.
에이전트가 있는지는 CLI 가 PATH 에 있거나 설정 폴더가 있는지로 봅니다.

처음 설정이나 새 에이전트를 깐 뒤에는 **`aw setup`** 이 편합니다. 권한 옵션, 에이전트 CLI, 스킬, PATH 를
차례로 점검하고, 터미널에서 돌리면 빠진 것마다 물어봅니다(권한 옵션과 새 스킬은 기본 `아니오`,
이미 넣은 스킬을 새 버전으로 바꾸는 건 기본 `예`).
터미널이 아니면 점검만 하고 아무것도 바꾸지 않습니다. 없는 에이전트 CLI 는 설치하지 않고 설치 명령만 알려 줍니다.

```
$ aw setup
[1/4] 권한 옵션
  켜져 있음: ~/.config/agent-worker/defaults   (내용: aw defaults)
[2/4] 에이전트 CLI
  claude    있음  ~/.local/bin/claude
  hermes    없음  설치: https://hermes-agent.nousresearch.com 의 설치 안내
  ...
[3/4] 에이전트 스킬
  agy           없음     ~/.gemini/config/skills/agent-worker
    넣을까요? [y/N]
```

에이전트마다 스킬을 읽는 폴더가 달라 각각 복사합니다.

| 에이전트 | 넣는 곳 | 확인 |
| --- | --- | --- |
| Claude Code | `~/.claude/skills/` | 실측 (2.1.280). `~/.agents/skills` 는 읽지 않음 |
| Codex | `~/.agents/skills/` | 실측 (codex-cli 0.145). `~/.codex/skills` 도 읽어서, 두 번 보이지 않게 거기엔 안 넣음 |
| Devin | `~/.agents/skills/` (Codex 와 같은 곳) | 실측 (3000.11). `~/.claude/skills` 도 읽어서 Claude Code 도 있으면 두 번 보임 (충돌은 없음) |
| agy | `~/.gemini/config/skills/` | 실측 (1.2.9). `~/.agents/skills` 는 읽지 않음 |
| Hermes | `~/.hermes/skills/` | 문서 기준. 저장소에서 바로 받을 수도 있음: `hermes skills install shaichoi/agent-worker/skills/agent-worker` |

- 같은 이름의 다른 스킬이 이미 있으면 덮어쓰지 않습니다. `aw skill remove` 와 `aw uninstall` 은 `aw` 가 넣은 것만 지웁니다.
- 새로 넣은 스킬은 에이전트를 새로 시작해야 보입니다.
- 스킬 내용은 `aw` 안에 들어 있어서 인터넷 없이 넣을 수 있고, 늘 그 `aw` 의 버전과 맞습니다.
  저장소의 `SKILL.md` 는 `aw skill show` 로 만든 것입니다. 고칠 때는 `aw` 의 `skill_text` 를 고치고
  `./aw skill show > skills/agent-worker/SKILL.md` 로 다시 만듭니다(테스트가 둘이 같은지 봅니다).

**Codex 는 샌드박스가 걸립니다.** Codex 의 기본 `workspace-write` 샌드박스에서는 작업 폴더 밖에 쓸 수 없고
네트워크도 막혀서, `aw` 가 워커 기록(`~/.local/share/agent-worker`)을 못 남기고 띄운 에이전트도 API 에
닿지 못합니다(실측: `Read-only file system`). 스킬은 Codex 에게 `aw` 명령을 샌드박스 밖에서 돌리도록
승인을 요청하라고 알려 줍니다.

- **대화형 Codex**(평소 쓰는 화면)는 `aw` 명령마다 이유를 붙여 승인 창을 띄우고, 승인하면 샌드박스 밖에서
  돌아 끝까지 됩니다(실측: agy 워커를 띄워 답을 받아 옴). 승인 창의
  **"Yes, and don't ask again for commands that start with `aw` (p)"** 를 고르면 그 뒤로는 묻지 않습니다
  (이 선택을 Codex 가 어디에, 얼마나 오래 기억하는지는 확인하지 않았습니다).
- **비대화형 `codex exec`** 는 승인할 사람이 없어 `aw` 를 쓸 수 없습니다. 샌드박스 때문이라고 알리고 멈춥니다(실측).
- 승인 창 대신 미리 허용해 두려면 Codex 의 [규칙](https://developers.openai.com/codex/rules)을 쓸 수 있습니다(문서 기준).
  그러면 Codex 가 승인 없이 `aw` 로 아무 명령이나 샌드박스 밖에서 돌릴 수 있게 된다는 점을 감안하세요.

  ```
  # ~/.codex/rules/default.rules
  prefix_rule(pattern=["aw"], decision="allow")
  ```

반대로 `aw` 로 띄운 Codex 워커(`codex exec`, 기본 옵션 `--sandbox workspace-write`)는 그 안에서 `aw` 를
돌릴 수 없어서, 워커가 워커를 또 띄우지 못합니다.

**워커가 워커를 낳지 않게** 워커 안에는 환경변수 `AW_WORKER`(그 워커 이름)가 들어 있습니다. 스킬은 이게 있으면
프롬프트가 분명히 요구하지 않는 한 워커를 더 띄우지 않도록 합니다.

**워커는 띄운 pane 과 끊고 띄웁니다.** tuios·herdr 같은 터미널 멀티플렉서는 pane 안의 셸에 이름표 환경변수
(`TUIOS_*`, `HERDR_*`)를 붙이고, claude·codex 에 설치한 훅이 이것을 보고 "이 pane 에서 도는 대화"를 알립니다.
워커가 이름표를 물려받으면 워커 대화가 그 pane 의 대화로 기록돼, 재부팅 뒤 tuios 가 그 pane 을 원래 대화 대신
워커 대화로 되살렸습니다(실측). 그래서 aw 는 이 변수들을 지우고(`-e` 로 직접 준 값은 넘김), 워커를 터미널에서도
떼어 띄웁니다(`setsid`, 없는 macOS 는 perl 의 `POSIX::setsid`). tuios 훅은 이름표가 없으면 터미널로 pane 을
찾기 때문입니다. 실측: 고치기 전에는 tuios pane 에서 띄운 `claude -p` 워커의 세션이 그 pane 에 기록됐고(Linux,
macOS), 고친 뒤에는 기록되지 않았습니다. pane 의 자격 증명(`TUIOS_PANE_TOKEN` 등)도 워커에 넘어가지 않습니다.

## 워커 지시문 (brief)

워커 프롬프트 **앞에** 붙는 지시문입니다. 권장값은 두 가지를 부탁합니다.

```
작업을 시작하기 전에, 첫 줄에 예상 소요 시간을 이 형식으로 적으세요: "예상 소요: 약 N분" (범위면 "예상 소요: 약 M~N분").
작업이 5분 넘게 걸리면 몇 분마다 지금 하는 일을 한 줄로 적으세요.
```

- **예상 소요 시간**을 `aw peek` 이 찾아 경과와 견줘 보여 줍니다(`예상 소요 : 약 15분 (3m 지남)`, 넘기면 `예상보다 5m 더 걸리는 중`).
  에이전트가 쓴 글에서만 찾아서, 프롬프트에 든 지시문의 예시를 답으로 읽지 않습니다.
- **중간 진행 한 줄**은 오래 도는 작업이 어디까지 왔는지 `aw peek` 의 최근 활동에 말로 보여 줍니다.
  kiro-cli 는 7분짜리 작업에서 단계마다 `1회차 완료, 2회차 실행 중입니다.` 처럼 남겼습니다(실측).
  모델이 얼마나 따르는지는 모델마다 다릅니다.
- **생각 과정을 적어 달라고는 하지 않습니다.** 0.12.0 까지의 권장값에는 "오래 생각해야 할 때도 한 번에 다
  생각하지 말고, 중간에 한 줄씩 진행을 남기며 이어 가세요" 가 있었습니다. 머리로 푸는 문제와 만나면 kiro-cli 의
  모델이 이를 생각 빼내기(`REASONING_EXTRACTION`)로 보고 거절해 도중에 멈췄습니다(실측: 4번 중 4번. 그 문장을
  빼면 3번 중 3번 정답, claude 는 그 문장이 있어도 정상). 예전 지시문을 쓰고 있으면 `aw brief` 와 `aw setup` 이
  알려 줍니다. `aw brief --init --force` 로 새 권장값을 받습니다.

```sh
aw brief                  # 지금 붙는 지시문
aw brief --init           # 권장값으로 켜기 (있으면 덮어쓰지 않음, --force 로 되돌리기)
aw run --no-brief -- ...  # 이번만 끄기 (그 셸에서 끄려면 AW_NO_BRIEF=1)
rm ~/.config/agent-worker/brief   # 아예 끄기
```

`install.sh` 가 설치할 때 권장값으로 켜 줍니다(`--no-brief` 면 안 켬). 파일은 마음대로 고쳐 써도 되고,
`#` 로 시작하는 줄은 붙지 않습니다.

붙는 곳은 프롬프트 위치를 아는 에이전트뿐입니다. 모르는 명령(빌드 스크립트 등)에는 붙이지 않습니다.

| 에이전트 | 붙는 곳 |
| --- | --- |
| claude, codex | 맨 끝 인자(프롬프트), 또는 `-f` 로 넣은 표준 입력 (codex `-`) |
| kiro-cli | `chat` 뒤 맨 끝 인자, 또는 `-f` 로 넣은 표준 입력 |
| agy | `-p='...'` / `-p ...` 의 값, 또는 `-f` 로 넣은 표준 입력 |
| devin | `-p` 바로 뒤 프롬프트, 또는 `--prompt-file` (지시문을 앞에 붙인 새 파일로 바꿔 넘김, 원래 파일은 그대로) |

`aw resume` 으로 이어할 때도 새 프롬프트에 한 번 붙어서, 추가 작업의 예상 시간을 다시 받습니다.
워커 기록의 `cmd.orig` 에는 붙이기 전 인자가, `cmd` 에는 실제로 넘긴 인자가 남습니다.

## 에이전트 고르기 (aw pick, 실험용)

작업을 [TypeSafe AI](https://typesafe.ai/) 의 **Jev** 에 보내 어느 에이전트가 맞는지, 그 에이전트의 어느 모델·추론 수준이
맞는지 고르게 하고 그대로 워커를 띄웁니다. Jev 는 글을 짓지 않고 정해 준 선택지 중 하나를 확신도와 함께 고르는 모델이라, 에이전트 고르기처럼
좁은 결정에 빠르고 쌉니다. 고른 뒤에는 그 에이전트의 정석 호출(`aw help agents`)로 `aw run` 을 부르므로
기본 옵션, 지시문, `-w` worktree 가 평소처럼 붙습니다. **실험용이라 꺼져 있고, 켜야 씁니다.**

```sh
aw pick on --key "$KEY"                       # 켜기 + 키 저장 (--key 를 빼면 터미널에서 가려서 물어봄)
aw pick --dry-run -- 'src/auth 를 검토해줘'    # 고르기만: 고른 것, 확신, 띄울 aw run 명령
aw pick -n review -- 'src/auth 를 검토해줘'    # 골라서 띄움
aw pick -n spec -w feat/x -f task.md          # 파일의 작업으로 (에이전트에도 파일로 넘김)
aw pick                                       # 상태: 켜짐, 키, 후보
aw pick off                                   # 끄기 (고친 설명과 키는 남겨 둠, aw pick on 으로 돌아옴)
```

```
고른 에이전트: codex   확신 0.99   (codex 1.00 · agy 0.00 · claude 0.00 · devin 0.00 · kiro-cli 0.00)
고른 모델    : gpt-6-astra@xhigh   확신 0.96   (gpt-6-astra@xhigh 0.97 · gpt-6-sol@high 0.03 · gpt-6-luna@medium 0.00)
워커 시작: review
  명령: codex exec --json --model gpt-6-astra -c model_reasoning_effort=xhigh src/auth 를 검토해줘
```

- **고르는 기준**은 `~/.config/agent-worker/pick` 의 설명입니다. 에이전트 줄 아래 들여 쓴 줄이 그 에이전트의
  모델 선택지입니다.

  ```
  codex OpenAI Codex CLI (GPT-6). For reviewing and critiquing existing material without changing it ...
    gpt-6-luna@medium GPT-6 Luna, fast and affordable, medium reasoning. For a quick, low-risk check ...
    gpt-6-sol@high GPT-6 Sol, OpenAI's workhorse coding model, high reasoning. The ordinary choice ...
    gpt-6-astra@xhigh GPT-6 Astra, ... For a review where a missed problem would be costly ...
  ```

  Jev 에는 요청 한 번에 Choice 질문을 여럿 보냅니다. 에이전트 하나, 그리고 모델 줄이 둘 이상인 후보마다 모델
  하나이고, 고른 에이전트의 모델 답만 씁니다(Jev 문서의 speculative fan-out). 선택지는 PATH 에 있는 에이전트뿐입니다.
  작업이 에이전트나 모델을 짚으면("codex 로 …") 그걸 고르라고 함께 보냅니다. 후보에서 빼려면 그 줄을 지우거나
  `#` 로 막고, 모델까지 고를 필요가 없으면 들여 쓴 줄을 지웁니다(그 에이전트는 기본값으로 돔).
  Jev 는 영어를 가장 잘 읽어 설명은 영어로 두는 편이 낫습니다.
- **권장 설명**은 실측으로 다듬었습니다. 다섯 CLI 의 모델·수준 목록을 실측으로 모으고, 초안을 codex 와 devin 에게
  `aw run` 으로 검토받은 뒤 네 가지 안을 실제 Jev 로 견줬습니다. 시험 작업은 `tests/pick-eval/` 에 있습니다.
  - `tasks.txt` (26개, 다듬을 때 쓴 것): 에이전트 26/26, 모델까지 25/26.
  - `heldout.txt` (24개, 정책만 주고 codex 가 따로 만든 것): 에이전트 24/24, 모델까지 18/24. 모델이 틀린 6개 중
    4개는 확신이 낮아 기본값으로 갔고 2개는 옆 단계를 골랐습니다. 권장 설명을 쓸 때 이 세트는 보지 않았지만, 결과를 본
    뒤 규칙 하나(Luna·Sol·Astra, Flash·Pro 라는 이름을 codex·agy 가 가져감)를 고쳤습니다. 고치기 전 에이전트는 22/24 였습니다.
  - codex 줄은 0.15.0 에서 GPT-5.6 에서 GPT-6 세대(luna / sol / astra)로 바꿨습니다. 그러면서 "Sol 로 꼼꼼히" 처럼 이름과
    난이도가 다른 줄을 가리키는 작업이 생겨, 보류 세트의 모델 점수가 19/24 에서 18/24 로 내려갔습니다(그 작업은 기본값으로 감).
  - 다시 재려면 `tests/pick-eval/run.sh [설명 파일]` (실제 Jev 에 작업마다 한 번 요청, 키 필요).

  정답표는 "누가 무엇을 맡는가" 라는 정책을 따른 것이라, Jev 가 그 정책대로 고르는지만 잽니다. 그 정책이 실제로 최선인지
  (예: 리뷰는 정말 codex 가 나은지, Gemini Pro 가 Flash 보다 나은지)는 재지 않습니다. 설명은 써 보며 고치세요.
- **추론 수준**은 `모델@수준` 으로 적고, aw 가 에이전트마다 맞는 옵션으로 바꿉니다: claude·agy `--effort`,
  codex `-c model_reasoning_effort=`, devin 은 이름에 이어 붙임(`swe-2@max` → `swe-2-max`). kiro-cli 는
  `--agent-engine v3` 를 같이 붙입니다(기본 엔진은 `--model` 을 무시). kiro-cli 의 `--effort` 는 실측에서 먹지
  않아서(모델을 바꾸면 세션이 `high` 로 잡힘) 권장값에는 수준을 적지 않았습니다.
- **확신이 낮으면 띄우지 않습니다.** 에이전트 확신이 `--min-confidence`(기본 0.5)보다 낮으면 분포만 보여 주고
  코드 3 으로 끝납니다. 직접 `aw run` 으로 고르거나, 1등을 그대로 쓰려면 `--min-confidence 0`. 모델 확신이 낮으면
  워커는 띄우고 모델만 기본값으로 둡니다.
- **빼기:** 이번엔 고르지 않을 에이전트나 모델 줄을 `--without` 으로 줍니다. `에이전트` 는 그 에이전트를, `에이전트:모델` 은
  수준과 상관없이 그 모델의 줄을, `에이전트:모델@수준` 은 그 줄 하나를 뺍니다. 여러 번 주거나 쉼표로 잇습니다
  (`aw pick --without devin,codex:gpt-6-astra -- '작업'`). 늘 빼려면 같은 문법을 `AW_PICK_WITHOUT` 에 둡니다(컴퓨터마다
  셸 설정에). 뺀 에이전트는 Jev 를 못 쓸 때 대신 띄우는 후보에서도 빠지고, 설명 파일에 없는 이름이면 알려 줍니다.
  설명 파일에서 그 줄을 `#` 로 막아도 됩니다.
- 후보나 모델 줄이 하나뿐이면 묻지 않고 그걸 씁니다. 고른 결과는 워커 `meta` 의 `picked`, `pick_confidence`,
  `pick_model`, `pick_model_confidence` 에 남고 `aw status` 에 보입니다.
- 종료 코드: `0` 띄움 (Jev 를 못 써서 대신 띄운 것 포함) / `1` 오류 (꺼짐, `--fallback none`, 대신 띄울 에이전트가 없음) /
  `3` 확신이 낮아 안 띄움.

**안 될 때**

- **Jev 를 못 쓰면** (키 없음, 네트워크, 402·403 권한·예산, 429 한도, 5xx 서버 오류, 읽을 수 없는 답) 일이 막히지 않게
  설명 파일의 첫 후보(권장값에서는 claude)로 띄웁니다. 모델은 기본값이고, 이유는 경고와 `meta` 의 `pick_jev_error` 에
  남습니다. 대신 띄울 에이전트는 `--fallback <에이전트>` 나 `AW_PICK_FALLBACK` 으로 바꾸고, `none` 이면 띄우지 않고
  코드 1 로 끝납니다. 요청 한 번은 연결 5초·전체 20초에서 끊고, 429·5xx 는 두 번, 연결 실패는 한 번 더 해 봅니다.
- **고른 모델을 에이전트가 거부하면** (없는 모델, 쓸 권한 없음) 같은 워커에서 모델 옵션만 빼고 한 번 더 돌립니다.
  워커가 2분 안에 실패하고 출력에 모델 탓이라는 문구가 있을 때만입니다. 실측으로 claude, codex, agy, devin, kiro-cli
  모두 없는 모델을 받으면 0~6초 안에 코드 1 과 그런 문구(`Unknown model`, `Invalid model ID` 등)를 냈습니다. 첫 시도는
  `out.model`, `err.model` 에, `meta` 에는 `pick_fallback` 이 남고, `aw resume` 은 다시 돈 명령으로 이어 갑니다.

**키**는 [console.typesafe.ai/keys](https://console.typesafe.ai/keys) 에서 받고, 셋 중 편한 방법으로 넘깁니다.
찾는 순서는 `--key` 인자, `TYPESAFE_API_KEY` 환경변수(TypeSafe SDK 와 같은 이름), `aw pick key` 로 저장한 파일입니다.

```sh
TYPESAFE_API_KEY=... aw pick -- '작업'       # 환경변수
aw pick --key ... -- '작업'                  # 이번만 인자로 (저장하지 않음)
printf '%s\n' "$KEY" | aw pick key           # 저장 (~/.config/agent-worker/typesafe-key, 나만 읽기 권한)
aw pick key "$KEY"                           # 인자로 저장
```

인자로 준 키는 셸 기록과 `aw` 프로세스의 `ps` 에 남을 수 있습니다. 기록이 걱정되면 환경변수나 표준 입력을 쓰세요.
`aw` 는 키를 `curl` 의 명령 인자에 싣지 않고(설정을 표준 입력으로 넘김) 워커 기록에도 남기지 않습니다.
Jev 로 보내는 것은 작업 글의 앞 12KB 와 후보 설명뿐이고, 저장소 파일은 보내지 않습니다. `curl` 이 필요합니다.

## 모델 목록 (aw models)

설치된 CLI 가 스스로 알려 주는 모델 목록을 가져와, 정해 둔 모델이 그 컴퓨터에서 실제로 쓸 수 있는지 봅니다.

```sh
aw models                   # 에이전트마다 모델 수, CLI 의 기본, 기본 옵션의 모델이 목록에 있는지
aw models devin             # 그 에이전트의 모델 이름, 한 줄에 하나 (CLI 의 기본은 앞에 '* ')
aw models --refresh         # CLI 에게 다시 물어 캐시를 새로 씀
```

```
에이전트  모델  CLI 기본            목록
claude    -     -                   목록 명령이 없어 확인하지 않음
codex     9     gpt-6-astra         ~/.codex/models_cache.json (codex 가 관리)
agy       23    -                   캐시 0s 전
            기본 옵션 --model gemini-helium: 목록에 있음
devin     704   -                   캐시 2m 전
            기본 옵션 --model swe-2-max: 목록에 있음
kiro-cli  20    auto                캐시 2m 전
            기본 옵션 --model claude-opus-5.5: 목록에 있음
```

- **정한 기본이 먼저입니다.** 기본 옵션(`aw defaults`)의 모델을 붙이기 전에 그 CLI 의 목록에 있는지 봅니다. 없으면(모델이
  바뀌었거나 없어졌으면) 그 줄을 빼서 CLI 자체의 기본 모델로 띄우고, `aw run` 출력과 워커 `meta` 의
  `default_model_dropped` 에 남깁니다. 다른 줄(권한 등)은 그대로 붙습니다.
- **목록을 모르면 정한 기본 그대로입니다.** claude 는 목록 명령이 없고, 설치 안 된 CLI 나 조회에 실패한 CLI 도
  확인하지 않습니다.
- `aw pick` 은 목록에 없는 모델 줄을 Jev 에 보내지 않습니다. `aw pick` 상태에는 `(목록에 없음)` 으로 보입니다.
- codex 의 `models_cache.json` 은 그 파일을 받은 codex 판(`client_version`)에 맞춘 목록이라, 설치된 `codex --version` 과
  판이 다르면 믿지 않고 목록을 모를 때처럼 정한 기본을 그대로 붙입니다. codex 를 올린 뒤에도 옛 판으로 떠 있는
  `codex app-server` 가 옛 목록을 다시 받아 쓰면 새 판에서 되는 모델(예: `gpt-6.2-sol`)이 빠지기 때문입니다(실측).
- 목록을 얻는 곳: codex 는 `~/.codex/models_cache.json` 과 `config.toml` 의 `model`(기본), agy 는 `agy models`, devin 은
  `devin models list`(모델 ID·계열·별칭 모두, `--model` 이 셋 다 받음), kiro-cli 는 `kiro-cli chat --list-models`(`*` 가 기본).
  agy 는 `gemini-helium` 처럼 수준을 뗀 이름도 목록의 `gemini-helium-high` 와 맞는 것으로 봅니다(`--effort` 와 함께 씀).
- 목록 명령이 느려서(실측: kiro-cli 1.4초, agy 4.7초, devin 5.5초) `~/.local/share/agent-worker/models/` 에 캐시합니다.
  `aw run` 은 캐시만 읽고, **찾는 모델이 캐시에 없을 때만** 한 번 새로 물어본 뒤 정합니다. 낡은 캐시 때문에 멀쩡한 기본을
  빼지 않고, 새로 받지 못하면 빼지 않습니다. codex 는 스스로 관리하는 파일을 그때그때 읽습니다.

## 게이트웨이 (aw gateway)

OpenAI·Anthropic 호환 API 를 내주는 게이트웨이(예: [OpenGateway](https://opengateway.ai/docs))의 모델을
codex·claude 워커로 돌립니다. 게이트웨이 하나를 두 에이전트의 프로필로 만들어 두고, 띄울 때 프로필 이름만 줍니다.

```sh
# 1. 만들기 (모델을 빼면 deepseek/deepseek-v4.1-flash-ultrafast)
aw gateway add opengateway [--model 모델]

# 2. 키 넣기 (화면에 안 보이게 물어봄. 빼기: aw gateway key opengateway --rm)
aw gateway key opengateway
aw gateway models opengateway        # 쓸 수 있는 모델: codex 는 Responses, claude 는 Messages 지원 모델

# 3. 띄우기 (--model 은 주지 않습니다)
aw run -n ds -- codex exec --json --profile opengateway "작업"
aw run -n ds --profile opengateway -- claude -p --output-format stream-json --verbose "작업"
```

| 만드는 것 | 위치 | |
| --- | --- | --- |
| codex 프로필 | `~/.codex/<이름>.config.toml` | 게이트웨이 정의(`<주소>/v1`, Responses API)까지 이 파일에 둡니다. `~/.codex/config.toml` 은 건드리지 않습니다 |
| claude 프로필 | `~/.claude-profiles/<이름>/` | 평소 Claude 설정과 따로인 설정 폴더(Messages API). 모델 별명(opus, sonnet, haiku)도 모두 이 모델로 |

- **키는 `aw gateway key` 로 넣습니다.** `~/.config/agent-worker/gateway-keys/<이름>` 에 나만 읽기(600)로 두고,
  aw 가 그 게이트웨이 프로필로 띄우는 워커에만 환경변수(`OPENGATEWAY_API_KEY`)로 넘깁니다. 프로필과 워커
  기록 파일에는 키가 남지 않습니다. 셸 설정에 그 환경변수를 export 해 두었으면 그쪽이 먼저 쓰입니다.
  다른 컴퓨터에는 `printf '%s' "$키" | ssh 그컴퓨터 aw gateway key opengateway` 로 넣을 수 있습니다.
  `aw run -e` 로 넘기면 워커 기록(`launch.sh`)에 그대로 남으니 쓰지 마세요.
- **add 는 게이트웨이의 모델 목록을 봅니다.** 목록에 없는 모델은 거절하고, 그 모델이 Responses 를 지원하지
  않으면 codex 쪽을, Messages 를 지원하지 않으면 claude 쪽을 만들지 않습니다(예: OpenGateway 의 Claude 모델은
  Responses 만 되어 codex 로만). 같은 이름으로 다시 하면 바꿉니다.
- **프로필이 모델을 정하면 기본 옵션의 모델 줄은 빠집니다.** codex 는 `--profile` 의 파일에 `model =` 이 있을 때,
  claude 는 `--profile` 의 `settings.json` 에 `ANTHROPIC_MODEL` 이 있을 때입니다. `aw resume` 도 같은 프로필로 잇습니다.
- **codex 는 처음 보는 모델에서 ChatGPT 연결 앱의 도구 정의를 요청마다 통째로 넣습니다.** github, google_drive,
  gmail 등을 합쳐 532KB, 요청당 입력이 약 17만 토큰이었습니다(아는 OpenAI 모델은 미뤄 둬서 약 1만 5천).
  그래서 프로필에서 `apps = false` 로 끕니다. 끈 뒤 같은 작업의 입력이 68만에서 7만 8천 토큰으로 줄었습니다.
- claude 쪽은 OpenGateway 가 입력 토큰을 0 으로 돌려줘서, 결과에 나오는 비용이 맞지 않습니다. 대시보드를 보세요.
- 다른 게이트웨이: `aw gateway add <이름> --url https://… --key-env 변수 --model 모델`. 지우기는 `aw gateway rm <이름>`
  이고, `aw uninstall` 도 aw 가 만든 프로필을 지웁니다. aw 가 만들지 않은 같은 이름의 파일은 건드리지 않습니다.

## 여러 계정 (aw profile)

claude, codex, agy 계정이 여럿이면 워커마다 계정을 고를 수 있습니다. 한 계정이 한도에 걸리면 다른 계정에서 같은
대화를 이어 가고, 여유가 가장 많은 계정을 aw 가 고르게 할 수도 있습니다.

계정마다 설정 폴더를 따로 둡니다. 자격 증명이 그 폴더에 들어가서 폴더를 나누면 계정이 나뉩니다.

| 에이전트 | 계정 폴더 | 기본 계정 (`default`) |
| --- | --- | --- |
| claude | `CLAUDE_CONFIG_DIR` = `~/.claude-profiles/<이름>` ([claude-profiles](https://github.com/shaichoi/claude-profiles)와 같음) | `~/.claude` (변수를 지움) |
| codex | `CODEX_HOME` = `~/.codex-profiles/<이름>` | `~/.codex` |
| agy | 명령에 `--gemini_dir ~/.gemini-profiles/<이름>` (ACP 는 `--gemini-dir`) | `~/.gemini` |

codex 는 계정이 `auth.json` 하나뿐이고 여러 계정 기능이 없어서, claude-profiles 와 같은 방식으로 폴더를 나눕니다.
계정과 상관없는 것은 기본 폴더로 링크해 같이 씁니다. 대화 기록·세션을 같이 쓰므로 계정을 바꿔도 같은 대화를
이을 수 있습니다(실측: 다른 `CODEX_HOME` 에서도 `sessions` 에 있는 세션을 찾음).

| 에이전트 | 같이 씀 (링크) | 계정마다 따로 |
| --- | --- | --- |
| claude | `settings.json projects plugins hooks commands agents skills CLAUDE.md` (`CLAUDE_PROFILE_SHARED`) | `.credentials.json`, `.claude.json`, 기록, 캐시 |
| codex | `config.toml AGENTS.md skills plugins hooks.json rules prompts sessions`, `<이름>.config.toml` (`AW_CODEX_SHARED`) | `auth.json`, 기록·상태 DB, 모델 목록 |
| agy | `GEMINI.md config`, `antigravity-cli/` 의 `settings.json conversations brain annotations implicit presence knowledge skills history.jsonl` (`AW_AGY_SHARED`) | `antigravity-cli/antigravity-oauth-token`(로그인), `plugin_data`(Gmail 등 플러그인의 Google 연결), 대화 목록 DB, 캐시·로그 |

agy 는 계정 폴더를 정하는 환경변수가 없어서 aw 가 띄우는 명령에 옵션으로 넣습니다. `-p` 의 도움말에는 없는 밑줄
철자 `--gemini_dir` 이지만 됩니다(실측 1.5.17·1.5.22, 1.5.12 도 옵션은 받음. 하이픈 철자는 `-p` 가 모르는 옵션). 기록(`args.orig`)에는 넣지
않아서 이어하기가 그때의 계정으로 다시 넣습니다. 대화는 폴더의 `conversations/<id>.db` 파일이라, 링크로 같이 쓰면 다른
계정 폴더에서도 이어집니다(실측 1.5.17: 링크한 폴더에서 만든 대화를 기본 폴더에서 이어 감. 같은 Google 계정의 두
폴더로 확인했고, 다른 계정끼리는 아직 해 보지 않았습니다). SQLite 파일(대화 목록 DB)은 링크하지 않고 폴더만 링크합니다.
mac 은 로그인이 키체인에 들어가 폴더마다 나뉘는지 확인하지 못했습니다.

**agy 계정은 본인 것만** 넣습니다. [Antigravity 약관](https://antigravity.google/terms)(2026-12)은 다른 하니스에서 agy 를
도구·하위 에이전트로 부르는 것은 허용하지만, 개인 계정의 권한을 여러 사용자가 나눠 쓰거나 모아 쓰는 것(sharing,
pooling, reselling)은 막습니다. 한 사람이 자기 계정 여러 개를 쓰는 것은 따로 적혀 있지 않습니다.

```sh
aw profile add codex work                 # 폴더와 링크를 만들고, 터미널이면 바로 로그인 (codex login)
aw profile add claude work-sub            # claude 는 claude auth login
aw profile login codex work --device-auth # 브라우저가 없는 곳(SSH)에서 로그인
aw profile add agy b                      # agy acp --gemini-dir <폴더> --login: 주소를 열고 받은 코드를 붙여 넣음 (SSH 에서도)
aw profile                                # 목록: 로그인한 계정과 최근 사용량
aw run --profile work -- codex exec --json "작업"
aw run --profile pool -- claude -p --output-format stream-json --verbose "작업"   # 계정 풀에서 여유가 가장 많은 계정
export AW_CODEX_PROFILE=work              # 셸 설정에 두면 codex 워커는 늘 그 계정으로
aw profile rm codex work                  # 계정 폴더를 지움 (로그인 정보도. 같이 쓰던 원본은 그대로)
```

```
$ aw profile
claude 계정   (aw run --profile <이름> -- claude …   늘 쓸 계정: AW_CLAUDE_PROFILE)
  * default            me@company.com · Acme · team           5시간 21% · 7일 6%  (12m 전 워커)
    work-sub           sub@company.com · Acme · team          사용량 모름
    게이트웨이 프로필 (계정 아님, aw gateway): opengateway

codex 계정   (aw run --profile <이름> -- codex …   늘 쓸 계정: AW_CODEX_PROFILE)
  * default            me@example.com · ChatGPT pro           7일 35%  (2h4m 전 워커)
    work               work@example.com · ChatGPT plus        로그인: aw profile login codex work
```

- **로그인한 계정**: claude 는 `claude auth status` 로 묻고(계정마다 1초쯤, `-q` 면 자격 증명 파일만 봄), codex 는
  `auth.json` 의 id_token 에서 이메일·요금제를 읽습니다(`codex login status` 는 이메일을 안 알려 줌). 토큰은 꺼내지 않습니다.
- **최근 사용량**: 그 계정으로 돈 가장 최근 aw 워커의 출력에서 읽습니다. claude 는 stream-json 의 `rate_limit_event`
  (5시간·7일 창의 사용률과 초기화 시각), codex 는 세션 파일의 `rate_limits`(주간 등)입니다. 초기화 시각이 지난 창은
  0% 로 봅니다. aw 밖에서 쓴 양은 모릅니다. agy 는 출력에 한도가 없어 계정마다 `agy -p /usage` 로 묻고(aw 밖에서 쓴
  양도 들어 있음), 이메일은 그 계정 폴더의 로그인 파일에 적힌 것(`id_token_email`)을 읽습니다.
- **`--profile pool`**: 계정 풀(로그인된 계정 중 [정해 둔 것](#계정-풀과-워커에-쓰지-않을-계정), 정하지 않았으면 모두)에서
  최근 사용량(창들 중 가장 높은 사용률)이 가장 적은 계정을 고릅니다. 사용량을 모르는 계정은 0 으로 봐서 먼저 씁니다.
  고른 계정과 후보들의 사용량을 띄울 때 알려 주고 meta 에 `profile_pool=1` 을 남깁니다.
  0.25 까지는 이름이 `auto` 였습니다. claude·codex 의 auto 모드(권한·승인 방식)와 헷갈려 바꿨고, `--profile auto`,
  `AW_*_PROFILE=auto`, `aw profile use … auto` 도 그대로 받습니다(이름이 바뀌었다고 알림).
  agy 는 계정마다 물은 사용량으로 고릅니다. `AW_AGY_USAGE_TTL` 초(기본 600)보다 오래됐으면 새로 묻고(계정들을 한꺼번에),
  워커 모델의 묶음 창만 봅니다. Gemini 모델 워커는 Claude·GPT 한도를, Claude·GPT 모델 워커는 Gemini 한도를 보지 않습니다.
- **고르는 순서**: `--profile` → `AW_CLAUDE_PROFILE`·`AW_CODEX_PROFILE`·`AW_AGY_PROFILE` → `aw profile use` 로 정해 둔 계정 → 셸의
  `CLAUDE_CONFIG_DIR`·`CODEX_HOME` 이 계정 폴더면 그 계정(claude-use 로 바꾼 셸 등) → `default`. 없는 계정이면 띄우지 않고
  만드는 법을 알려 줍니다.

### claude 의 긴 토큰 (claude setup-token)

`claude setup-token` 은 1년 가는 토큰(`sk-ant-oat…`)을 줍니다. 계정마다 넣어 두면 그 계정으로 띄우는 워커는 로그인
대신 이 토큰(`CLAUDE_CODE_OAUTH_TOKEN`)으로 돕니다. 로그인은 몇 시간마다 갱신되고, 여러 워커가 함께 갱신하다 풀리기도
합니다. 긴 토큰은 추론 전용이라 Remote Control·Chrome 은 안 되지만 워커(`-p`)에는 필요 없습니다.

```sh
claude setup-token                       # 브라우저에서 그 계정으로 로그인하면 토큰이 나옴
aw profile token claude work-a           # 붙여 넣음 (화면에 안 보임, 표준 입력 한 줄도 됨. 인자로는 안 받음)
aw run --profile work-a -- claude -p …   # 이 토큰으로 돎 ("저장한 긴 토큰으로" 라고 알림)
aw run --profile work-a --no-token -- …  # 이번만 로그인으로
aw profile token claude work-a --clear   # 지움
```

- 토큰은 `~/.config/agent-worker/tokens/claude@<계정>`(`AW_TOKENS`, 나만 읽기)에 두고 띄울 때 읽습니다. 워커 기록
  (`launch.sh`, `meta`, 명령)에는 남지 않고, meta 에는 `auth=token` 만 적습니다.
- 이 변수는 계정 폴더의 로그인보다 먼저입니다(실측 2.1.332: 있으면 `claude auth status` 가 `oauth_token`). 그래서 계정이
  정해진 워커는 aw 가 정합니다. 그 계정의 토큰이 있으면 그것을 넣고, 없으면 지웁니다. 셸에 둔 토큰이 다른 계정의
  워커를 그 토큰의 계정으로 돌리지 않게 하려는 것입니다. 기본 계정에 넣어 둔 토큰이 없으면 셸의 것을 그대로 둡니다.
- 게이트웨이 프로필이나 `ANTHROPIC_BASE_URL` 이 있는 워커에는 넣지 않습니다(구독 토큰이 다른 주소로 가지 않게).
  `-e CLAUDE_CODE_OAUTH_TOKEN=…` 으로 직접 준 것은 그대로 둡니다.
- 토큰이 거절되면(`401 Invalid bearer token` 등) `aw wait`·`aw status` 가 알립니다. aw 는 토큰이 그 계정 것인지 확인하지
  못합니다(토큰으로는 `claude auth status` 가 이메일을 알려 주지 않음). `aw profile` 목록에는 "긴 토큰"으로 보입니다.
- codex 의 비슷한 것(개인 접근 토큰, `CODEX_ACCESS_TOKEN`)은 ChatGPT Business·Enterprise 워크스페이스에서만 만들 수
  있어 넣지 않았습니다.

### 계정마다 기본 모델·수준

```sh
aw profile set claude work-a --model claude-sonnet-5 --effort high
aw profile set codex work --model gpt-6-astra --effort xhigh   # codex 의 수준은 -c model_reasoning_effort=
aw profile set agy b --model gemini-4-neon --effort high
aw profile set claude work-a                                   # 보기
aw profile set claude work-a --clear                           # 지우기 (일반 기본값을 씀)
```

[기본 옵션 파일](#기본-옵션-권한-우회-모델)에 `명령@계정` 줄(`claude@work-a --model claude-sonnet-5`)로 들어갑니다. 그 계정으로
띄우는 워커(`--profile work-a`, pool 로 골라도)에는 이 줄이 먼저 붙고, 같은 옵션을 가진 일반 줄(`claude --model …`)은 빠집니다.
모델만 정하면 수준은 일반 기본값을 씁니다. `--model` 을 직접 주면 그게 먼저입니다. `aw defaults set claude@work-a …` 로
직접 고쳐도 같습니다. 이어하기는 계정을 바꿔 이어도 원래 워커의 모델·수준을 그대로 씁니다. `aw profile` 목록에 계정마다
"기본 모델·수준" 으로 보입니다.

codex 의 `-c 키=값` 줄은 이제 같은 키(`-c model_reasoning_effort=…`)를 직접 준 때만 빠집니다. 전에는 `-c` 가 하나라도
있으면 빠졌습니다.

### 계정 풀과 워커에 쓰지 않을 계정

오케스트레이션을 맡은 계정처럼 워커에 쓰지 않을 계정이 있으면, `--profile pool` 이 고를 계정 풀에서 빼고 `--profile`
없이 띄울 때도 계정 풀에서 고르게 둡니다. 설정은 `~/.config/agent-worker/profiles`(`AW_PROFILES`)에 저장되고 컴퓨터마다 따로입니다.

```sh
aw profile pool claude work-a work-b   # 계정 풀: --profile pool 은 이 계정들 중에서만 (같으면 적은 순서대로)
aw profile use claude pool             # --profile 없이 띄워도 pool (늘 계정 풀에서 고름)
aw profile pool claude --clear         # 정해 둔 풀을 지움 (로그인된 계정 모두가 후보)
aw profile use claude --clear          # use 를 지움
```

```
$ aw profile claude
claude 계정   (aw run --profile <이름> -- claude …)
  --profile 없이 띄우면: pool   (aw profile use)
  계정 풀: work-a work-b   (aw profile pool claude)
    default            me@company.com · Acme · team           5시간 13% · 7일 87%  (3m 전 워커)
    work-a             a@company.com · Acme · team            5시간 0% · 7일 0%  (6m 전 워커)
    work-b             b@company.com · Acme · team            사용량 모름
```

`use` 는 셸의 `CLAUDE_CONFIG_DIR`(claude-use)보다 먼저라, 오케스트레이터가 그 계정으로 바꾼 셸에서 돌아도 워커는 풀의
계정으로 갑니다. `AW_*_PROFILE` 과 직접 준 `--profile` 은 그보다 먼저입니다. `aw profile rm` 으로 계정을 지우면 풀과
`use` 에서도 뺍니다.
- **peek·이어하기·후보 목록·모델 고정**이 워커의 계정 폴더에서 대화 기록·세션 파일을 찾습니다(meta 의 `profile`, `codex_home`).

### 한도에 걸리면 다른 계정으로

`aw wait`·`aw status` 가 한도에 걸린 것 같으면 알립니다. claude 의 `rate_limit_event` 가 `rejected` 이거나, codex 사용률이
100% 이거나, 출력 끝에 한도 문구가 있을 때입니다. agy 는 오류 출력의 한도 문구로 알아채고, 그 계정의 사용량을 물어
언제 풀리는지 보입니다([agy](#agy--antigravity-cli-gemini)). agy 계정이 둘 이상이면 다른 계정으로 잇는 법도 알립니다.

```
c3: failed (종료 코드 1)
  한도: claude 계정 default 이 한도에 걸린 것 같습니다 (사용 한도에 걸림).
        다른 계정으로 같은 대화를 이으려면: aw resume c3 --profile pool -- '이어서 해줘'   (계정: aw profile)
```

`aw resume <워커> --profile <다른 계정>` 은 같은 세션을 그 계정에서 잇습니다. 계정마다 캐시가 따로라 앞 대화를
다시 읽습니다. 그 계정에서 세션이 안 보이면(대화 기록·세션을 같이 쓰지 않는 폴더) 거절하고, `aw profile add` 로 빠진
링크를 채우라고 알려 줍니다. `--profile` 없이 이으면 원래 계정입니다(지금 셸의 `AW_*_PROFILE` 을 따르지 않음).

### 알아 둘 점

- **로그인은 컴퓨터마다 따로** 합니다. 토큰 파일을 복사하면 갱신할 때 서로 어긋납니다(claude-profiles 와 같은 권고).
- codex 자신의 `--profile <이름>`(`--` 뒤)은 설정 묶음(`<이름>.config.toml`, `aw gateway` 가 쓰는 것)이고, aw 의
  `--profile`(`--` 앞)은 계정입니다. 같이 쓸 수 있습니다: `aw run --profile work -- codex exec --json --profile opengateway "작업"`.
  `aw gateway add` 는 만든 codex 설정 묶음을 계정 폴더에도 링크합니다.
- 세 컴퓨터 모두 codex 자격 증명이 파일(`auth.json`)이었고, mac 의 claude 도 파일(`.credentials.json`)이었습니다.
  claude 가 키체인에만 자격 증명을 둔 mac 이면 폴더를 나눴을 때 계정이 나뉘는지 확인하지 못했고, `aw profile -q` 는
  `모름` 으로 보입니다.

## 기본 옵션 (권한 우회, 모델)

무인 워커는 승인 프롬프트를 만나면 멈추거나 조용히 거부됩니다. 그래서 에이전트별로
"사람 없이 돌 때" 필요한 옵션을 **명령 뒤에 자동으로 붙일 수 있습니다.** 모델을 따로
말하지 않았을 때 쓸 모델(agy, devin, kiro-cli)도 같은 파일에 둡니다.

권한을 올리는 일이라 `aw` 가 제멋대로 하지 않습니다. **설정 파일이 있을 때만**
적용합니다. `install.sh` 가 설치할 때 그 파일을 만들어 주므로 안내대로 설치했다면
아래 표가 바로 적용됩니다. 원하지 않으면 `./install.sh --no-defaults` 로 설치하거나
나중에 파일을 지우면 됩니다.

```sh
aw defaults                            # 지금 적용 중인 것 (파일 내용과, 파일에 없는 권장값)
aw defaults get agy                    # agy 에 붙는 묶음을 한 줄에 하나씩
aw defaults get agy --model            # 그중 --model 이 든 묶음만 → --model gemini-helium --effort high
aw defaults set agy --model gemini-4-neon-high     # 옵션이 겹치는 줄을 바꿈 (없으면 넣음)
aw defaults set agy --model gemini-helium --effort xhigh    # 줄이 통째로 바뀌니 수준만 바꿀 때도 모델을 같이
aw defaults unset agy --model          # 그 줄을 뺌 (옵션을 빼면 그 명령의 줄 전부)
aw defaults --init                     # 권장값으로 켜기 (--force 면 되돌리기)
rm ~/.config/agent-worker/defaults     # 끄기
```

```sh
$ aw run -n a1 -- agy -p='리팩터링'
워커 시작: a1
  명령: agy -p=리팩터링 --dangerously-skip-permissions --model gemini-helium --effort high
  (ACP 로 띄움: agy acp --dangerously-skip-permissions, 모델 gemini-helium-high)
```

| 명령 | 붙는 옵션 (한 줄이 한 묶음) |
| --- | --- |
| `agy` | `--dangerously-skip-permissions` |
| | `--model gemini-helium --effort high` |
| `claude` | `--permission-mode bypassPermissions` |
| | `--model claude-opus-5-5` |
| | `--effort xhigh` (모델과 따로 두어, 모델만 바꿔도 xhigh 가 남음) |
| `devin` | `--permission-mode dangerous --respect-workspace-trust false` |
| | `--model swe-2-max` |
| `codex` | `--sandbox workspace-write` |
| | `--model gpt-6.2-sol` (codex 0.174 부터 목록에 있음. 없으면 `codex update`) |
| | `-c model_reasoning_effort=high` (모델과 따로 두어, 없으면 컴퓨터마다 다른 codex 설정을 따름) |
| `kiro-cli` | `--trust-all-tools` |
| | `--model claude-opus-5.5` |
| | `--agent-engine v3` (기본 엔진 v2 는 `--model` 을 무시해서, [위](#kiro-cli--kiro-cli) 참고) |

- **설정 파일이 없으면 아무것도 붙지 않습니다.** 파일을 받아 바로 실행한 사람에게
  권한이 조용히 올라가는 일은 없습니다. 파일이 없을 때 `aw defaults set` 을 하면 그 줄만 든
  파일을 만듭니다(권한 우회는 켜지 않음)
- 붙인 내용은 **항상 화면에 찍습니다**
- **한 줄이 한 묶음입니다.** 한 명령의 줄을 모두 붙이되, 그 줄의 옵션 중 **하나라도** 이미 있으면
  그 줄 전체를 건너뜁니다. 그래서 `--model` 이나 `--effort` 를 직접 주면 agy 의 모델 줄만 빠지고
  권한 줄은 붙습니다. `--effort low` 만 주면 모델도 같이 빠져 agy 자체 기본 모델로 돌므로, 그때는
  `--model gemini-helium --effort low` 로 둘 다 줍니다. 같은 옵션이 여러 줄에 있으면 앞 줄만 붙습니다
- 이름은 달라도 같은 설정을 고르는 옵션은 같은 것으로 칩니다. codex 는 `--sandbox`·`-s`·`--approve-for-me`·
  `--full-auto`·`--dangerously-bypass-approvals-and-sandbox` 중 하나를 직접 주면 `--sandbox workspace-write` 줄이
  빠집니다(`--approve-for-me` 는 `--sandbox` 와 같이 주면 codex 가 인자 충돌로 끝남). kiro-cli 는 `-a`·`--trust-all-tools`,
  `--v1`~`--v3`·`--agent-engine`, codex 는 `-m`·`--model` 입니다
- 그 대신 한 줄 안의 옵션은 같이 붙고 같이 빠집니다. `devin` 에 `--permission-mode` 를 직접 주면
  `--respect-workspace-trust false` 도 함께 빠져 worktree 에서 실패합니다. 그때는 둘 다 직접 넘기거나
  줄을 나누세요
- 한 번만 끄려면 `--no-defaults`, 그 셸에서 끄려면 `AW_NO_DEFAULTS=1`
- 파일을 직접 고쳐도 됩니다. `~/.config/agent-worker/defaults` 에 `명령이름 옵션...` 한 줄씩
  (`#` 뒤는 주석). 값에 공백이 든 옵션은 적을 수 없습니다
- **예전에 설치했다면** 파일이 그대로 남아 새 권장값(kiro-cli, 모델)이 없습니다. `aw defaults` 가
  "권장값 중 이 파일에 없는 줄" 로 알려 주니 `aw defaults set` 으로 넣거나, 고친 게 없으면
  `aw defaults --init --force` 로 새 권장값을 받습니다. 주석 처리해 끈 줄은 알리지 않습니다

```
myagent --yolo --quiet
agy --model gemini-4-neon-high
kiro-cli --model claude-sonnet-5
```

**이게 무슨 뜻인지는 분명히 알고 쓰세요.** 권한 우회는 그 에이전트가 승인 없이 파일을 고치고
셸 명령을 실행한다는 뜻입니다. 사람이 안 보는 워커라서 켜는 것이므로, 중요한 작업 트리에서는
`-w` 로 worktree 를 떼어 놓고 돌리길 권합니다.

```sh
aw run -n risky -w feat/experiment -- agy -p='대규모 리팩터링'
```

## 컨텍스트 한도 경고

`--stdin-file`로 넣는 입력이 에이전트의 컨텍스트 창에 비해 너무 크면 실행 전에 알려줍니다.
막지는 않고 경고만 합니다.

```
$ aw run -f huge-spec.md -- devin -p
경고: 입력이 약 740000 토큰으로 devin 의 컨텍스트 한도 262000 에 가깝습니다.
  (바이트 기준 어림값입니다. 에이전트가 읽을 저장소 파일은 포함되지 않았습니다.)
  나눠서 넣거나 --max-input-tokens 로 한도를 조정하세요.
```

기본 표는 `aw contexts`로 봅니다.

| 명령 | 토큰 | 근거 |
| --- | --- | --- |
| `devin` | 262,000 | Devin 자체 모델 SWE-2 / SWE-1.7 이 262K (`devin models list` 확인). 기본 옵션을 켜 두면 SWE-2 |
| `claude` | 1,000,000 | Claude Opus 5 (`claude -p --output-format json` 의 `contextWindow`) |
| `agy` | 1,000,000 | Antigravity CLI 기본 Gemini 계열 |
| `codex` | 400,000 | 참고값 |
| `kiro-cli` | 1,000,000 | Claude Opus 5.5 (`kiro-cli chat --list-models` 의 "1M context window") |
| `aider` | 200,000 | 참고값 |

**Devin은 `--model`로 다른 모델을 고를 수 있고 그때는 1M입니다** (Claude Opus 5, Sonnet 5,
GPT-5.6, Gemini 3.8 Flash 모두 1M). 그런 경우엔 `--max-input-tokens 1000000`으로 덮어쓰세요.

```sh
aw run --max-input-tokens 1000000 -- devin -p "..." --model gemini-3-8-flash-high
```

값을 바꾸려면 `~/.config/agent-worker/contexts`에 `명령이름 토큰수`를 적습니다.
같은 이름이 있으면 나중 줄이 이깁니다.

```
devin 1000000
mytool 128000
```

두 가지는 분명히 해둡니다. **토큰 수는 바이트 기준 어림값입니다** — ASCII는 4바이트/토큰,
한글 같은 비ASCII는 2바이트/토큰으로 잡아 안전한 쪽으로 계산합니다. 정확한 토크나이저가
아닙니다. 그리고 **이 검사는 입력 파일만 봅니다** — 에이전트가 저장소에서 읽어 들이는 파일이
보통 더 큰 비중이라, 경고가 없다고 안심할 일은 아닙니다.

## 워커 기록

`~/.local/share/agent-worker/workers/<이름>/`에 남습니다. `AW_HOME`으로 바꿀 수 있습니다.

| 파일 | 내용 |
| --- | --- |
| `meta` | 이름, 디렉터리, 시작 시각, 부팅 ID, 계정(`profile`, 계정 풀에서 골랐으면 `profile_pool`), codex 의 `codex_home`, worktree, 꼬리표, 세션 ID, 이어한 출처(`resumed_from`, 갈래면 `fork_of`). aw 가 코드를 바꿨으면 원래 코드와 사유(`agent_exit`, `fail_reason`) |
| `cmd` | 실행한 인자 (한 줄에 하나). `aw say` 모드면 프롬프트가 든 명령이고, 실제 실행은 `launch.sh` |
| `args` | `cmd` 와 같은 인자를 따옴표로 감싼 그대로 (`aw resume` 이 원래 모델·수준을 여기서 읽음) |
| `limits` | 끝난 워커의 한도 사용량 (출력에서 한 번 읽어 둔 것, `aw profile` 과 `--profile pool` 이 씀) |
| `cmd.orig` / `args.orig` | 기본 옵션·지시문을 붙이기 전, 사용자가 준 인자. `cmd.orig` 는 한 줄에 하나(사람이 읽는 용), `args.orig` 는 따옴표로 감싼 그대로라 여러 줄 프롬프트도 온전합니다(`aw resume` 이 읽음) |
| `out` / `err` | 표준 출력 / 표준 오류 |
| `exit` | 종료 코드 (생기면 끝난 것) |
| `input_tokens_est` / `context_limit` | 입력 크기 어림값과 적용된 한도 (meta 안) |
| `run.sh` / `launch.sh` | 실제로 돌린 스크립트 (그대로 다시 실행 가능) |
| `inbox` | (`aw say`) claude 의 표준 입력. 첫 줄이 프롬프트, `aw say` 가 한 줄씩 덧붙임 |
| `say.sh`, `tailpid`, `inbox.closed` | (`aw say`) 일을 마치면 입력을 닫는 감시, inbox 를 따라가는 `tail`, 닫았다는 표시 |
| `fallback.sh`, `out.model`, `err.model` | `aw pick` 이 고른 모델이 거부될 때 대신 돌리는 스크립트와 첫 시도의 출력 |
| `acp.sh`, `acp.conf`, `acp.prompt` | (ACP 워커) ACP 클라이언트, 그 설정(세션·모델·수준), JSON 문자열로 바꾼 첫 프롬프트. `inbox` 는 에이전트에 보낸 요청들 |
| `handoff.md`, `handoff.prompt`, `task.txt` | (`aw handoff`) 인계 메모, 새 워커에 넣은 프롬프트, 넘겨받은 워커의 원래 작업 |
| `handoff.gone.<이름>.md`, `handoff.N.md` | (`aw handoff`) 지워진 넘겨받은 워커의 흔적, 다시 넘기기 전의 인계 메모 |
| `chain.q`, `chain.n`, `chain.pid` | (codex) `aw say` 로 받아 둔 메시지, 받은 수, 지금 도는 codex 의 pid (`pid` 는 이어 돌리는 셸) |
| `app.session`, `app.queue`, `app.delivered` | (Codex app-server) 스레드 ID, `aw say`로 받은 메시지, 서버가 수신을 확인한 수. `inbox`는 서버에 보낸 요청이고, `out`에는 `exec --json` 형식으로 옮긴 턴, 명령, 답이 남습니다. |
| `live` | Codex app-server에서 `aw follow` 와 `aw wait --follow` 가 읽는 파일. `out` 의 사건과 답 조각, 생각 시작과 도구 호출을 순서대로 기록합니다. |
| `acp.session`, `acp.ready`, `acp.exit` | (ACP 워커) 연 세션 ID, 첫 프롬프트를 보냈다는 표시(`aw say` 가 기다림), 판정(`코드 사유`) |

상태는 `running`(pid 살아 있음), `done`(코드 0), `failed`(0 아님. kiro-cli 의 거절·권한 거부·오류는 코드 0 이어도
aw 가 1 로 남김, [위](#kiro-cli--kiro-cli) 참고), `stopped`(`aw stop`),
`lost`(종료 코드 없이 프로세스가 사라짐)입니다. 재부팅 전에 띄운 워커도 `lost` 입니다. pid 는 재부팅 뒤 다른
프로세스가 다시 쓰므로, 띄울 때 `meta` 에 부팅 ID 를 적어 두고 다르면 pid 를 보지 않습니다(`aw stop` 도 신호를 보내지 않음).

`lost` 워커만 치우려면 `aw prune` 입니다(`--dry-run` 으로 미리 보기). 끝난 워커(`done`·`failed`·`stopped`)는 남깁니다.
프로세스 그룹에 아직 살아 있는 것(에이전트가 띄운 서버 등)이 있거나 worktree 에 커밋하지 않은 변경이 있으면
지우지 않고 알려 줍니다. 앞의 것은 `aw stop`, 뒤의 것은 살펴본 뒤 `aw rm` 으로 지웁니다.

## 기계로 읽기 (list --json, status --json)

다른 도구가 aw 를 부를 때는 사람용 출력 대신 이것을 읽습니다.

```sh
aw list --json                              # 모든 워커 (배열)
aw list --json --state failed,lost --limit 20   # 거르기: --state(쉼표로 여럿) --name '글롭' --tag --agent --limit N(최근 N 개)
aw status job --json                        # 워커 하나 (객체). 그런 워커가 없으면 종료 코드 4
```

| 필드 | 뜻 |
| --- | --- |
| `name` `state` `dir` `cmd` `session` | 이름, 상태(`running` `done` `failed` `stopped` `lost`), 작업 폴더, 명령, 세션 ID |
| `exit` `started` `finished` `elapsed` | 종료 코드(문자열, 없으면 `""`), 띄운 시각(epoch), 끝난 시각(문자열), 경과(초) |
| `agent` `model` `effort` `profile` | 에이전트, 붙은 모델·수준(기본 옵션 포함), 계정 |
| `tag` `worktree` `branch` `acp` `resumed_from` `fork_of` `handed_from` `handed_to` | 꼬리표, worktree, ACP 로 띄웠는지, 이은·갈라진 원래 워커, [넘긴·넘겨받은](#워커-교체-aw-handoff) 워커 |
| `limit` | 한도에 걸려 끝났는지 (`true`/`false`, 아직 모르면 `null`) |
| `reason` | 끝난 사유: `limit`, `exit`(0 아닌 코드), `stopped`, `lost`, kiro-cli 의 `model_refused`·`tools_denied`·`agent_error`, ACP 판정 `acp_error`·`acp_timeout`·`acp_cancelled`·`acp_refusal`·`acp_none`. 성공·도는 중이면 `null` |
| `resets_at` | 한도가 풀리는 시각(epoch, 모르면 `null`). agy 는 오류의 "Resets in …"(없으면 그 계정의 `/usage`), claude·codex 는 워커 출력의 다 쓴 한도 창 |

- 워커 수백 개도 1초 안팎입니다(실측 321개: 20초 → 0.2초). awk 한 번이 워커들의 기록 파일을 읽고, 끝나지 않은 워커만
  프로세스를 확인합니다. 끝난 워커에서 한 번만 하면 되는 일(세션 ID 찾기, 한도 확인)은 결과를 `meta` 에 적어 둡니다.
- 예전 필드(`name` `state` `exit` `started` `finished` `dir` `session` `cmd`)는 모양을 그대로 두었습니다.
- 종료 코드: 그런 워커가 없으면 **4**(`status` `result` `logs` `peek` `follow` `wait` `stop` `rm` `say` `resume` 모두), 그 밖의 오류는 1.
- `aw profile -q --json` 도 같은 방식으로 빨라졌습니다(321개에서 2.3초 → 0.35초). `-q` 는 claude 의 `auth status`·agy 의
  `/usage` 를 묻지 않고 저장된 것만 봅니다.

## 새 버전 확인과 올리기 (aw update)

aw 는 하루 한 번, 사람이 보는 명령(`run` `list` `status` `peek` `help`)을 부를 때 GitHub 의 공식 `aw` 앞 2KB 만 받아
판(`AW_VERSION`)을 읽어 둡니다. 뒤에서 하므로 명령은 기다리지 않고, 실패해도 조용히 넘어갑니다. 더 새 판이 있으면 오류
출력에 한 줄 알립니다(알림도 하루 한 번, `--json` 출력에는 알리지 않음). 보내는 것은 그 파일을 받는 요청뿐입니다.

```sh
aw version                 # 지금 판 (새 판을 알고 있으면 함께)
aw version --check         # 지금 바로 GitHub 에 물음
aw update                  # 새 판이면 판과 바뀐 내용 주소를 보여 주고 올릴지 물음 (터미널이 아니면 묻지 않고 그만둠)
aw update -y               # 묻지 않고 바로 올림: 공식 install.sh 로 지금 aw 가 있는 곳에 다시 깔고, 넣어 둔 스킬도 바꿈
aw update --force          # 최신이어도 다시 깔기
aw version --check off     # 끄기 (이 컴퓨터에 저장, 다시 켜기: --check on)
export AW_UPDATE_CHECK=0   # 셸에서 끄기
```

받아 둔 결과는 `$AW_HOME/update`(물은 시각, 최신 판, 알린 시각)입니다. 묻는 간격은 `AW_UPDATE_EVERY`(초, 기본 86400).

`aw update` 는 설치 방법(`curl -fsSL …/install.sh | sh`)과 같은 길입니다. PATH 의 `aw` 가 있는 곳(`--prefix`)에 다시 깔고,
이미 넣어 둔 에이전트 스킬을 새 판으로 바꿉니다(터미널이 아니면 새로 넣지는 않음). 기본 옵션·지시문·워커 기록은
그대로이고, 최신이면 아무것도 하지 않습니다. 에이전트는 사용자가 올리라고 할 때만 `aw update -y` 로 부릅니다(스킬에 적힘).

## 환경변수

| 변수 | 기본값 | 쓰임 |
| --- | --- | --- |
| `AW_HOME` | `~/.local/share/agent-worker` | 워커 기록 위치 |
| `AW_CONFIG` | `~/.config/agent-worker/contexts` | 컨텍스트 한도 설정 파일 |
| `AW_DEFAULTS` | `~/.config/agent-worker/defaults` | 에이전트별 기본 옵션(권한, 모델) 파일 |
| `AW_NO_DEFAULTS` | (없음) | `1` 이면 기본 옵션을 붙이지 않음 |
| `AW_PREFIX` | `~/.local/bin` | `install.sh` / `aw uninstall` 의 설치 위치 |
| `AW_WORKER` | (워커 안에서만) | `aw` 가 워커에 넣어 주는 그 워커 이름. 중첩 확인용. 반대로 `TUIOS_*`·`HERDR_*` 는 워커에서 지움 |
| `AW_QUIET` | `300` | `aw peek` 이 조용함을 알리는 기준(초) |
| `AW_CLAUDE_PROFILE` | (없음) | `--profile` 을 주지 않은 claude 워커가 쓸 계정 (`~/.claude-profiles/<이름>`, `default` 는 기본 계정, `pool`) |
| `AW_CODEX_PROFILE` | (없음) | `--profile` 을 주지 않은 codex 워커가 쓸 계정 (`~/.codex-profiles/<이름>`, `default`, `pool`) |
| `AW_AGY_PROFILE` | (없음) | `--profile` 을 주지 않은 agy 워커가 쓸 계정 (`~/.gemini-profiles/<이름>`, `default`, `pool`) |
| `AW_AGY_USAGE_TTL` | `600` | agy 의 `--profile pool` 이 이보다 오래된(초) 사용량은 새로 물음 |
| `AW_PROFILES` | `~/.config/agent-worker/profiles` | `aw profile pool`·`aw profile use` 가 쓰는 계정 설정 (계정 풀, --profile 없을 때 쓸 계정) |
| `CLAUDE_PROFILE_ROOT` / `CODEX_PROFILE_ROOT` / `AGY_PROFILE_ROOT` | `~/.claude-profiles` / `~/.codex-profiles` / `~/.gemini-profiles` | 계정 폴더들이 있는 곳 |
| `CLAUDE_PROFILE_SHARED` / `AW_CODEX_SHARED` / `AW_AGY_SHARED` | ([여러 계정](#여러-계정-aw-profile)의 표) | 계정 폴더에서 기본 폴더로 링크해 같이 쓸 것 (공백으로 구분) |
| `AW_BRIEF` | `~/.config/agent-worker/brief` | 워커 지시문 파일 |
| `AW_NO_BRIEF` | (없음) | `1` 이면 지시문을 붙이지 않음 |
| `AW_NO_SAY` | (없음) | `1`이면 Claude와 Codex 워커에서 메시지 받기를 끔 (`--no-say`) |
| `AW_ACP` | `1` | `0` 이면 agy·devin 을 ACP 대신 `-p` 로 띄움 (`--no-acp` 와 같음) |
| `AW_APP_SERVER` | `0` | `1`이면 Codex 워커에서 app-server를 켬. 한 번만 끄려면 `--no-app-server` |
| `AW_UPDATE_CHECK` | `1` | `0` 이면 [새 버전 확인](#새-버전-확인과-올리기-aw-update)을 하지 않음 (`aw version --check off` 는 이 컴퓨터에 저장) |
| `AW_UPDATE_EVERY` / `AW_UPDATE_URL` / `AW_INSTALL_URL` | `86400` / GitHub 의 `aw` / GitHub 의 `install.sh` | 새 버전을 묻는 간격(초), 물을 주소, `aw update` 가 받을 설치 스크립트 |
| `AW_TOKENS` | `~/.config/agent-worker/tokens` | claude 의 긴 토큰을 계정마다 두는 곳 (`aw profile token`) |
| `AW_NO_TOKEN` | (없음) | `1` 이면 claude 워커에 저장한 긴 토큰을 넣지 않음 (`--no-token`) |
| `AW_PICK` | `~/.config/agent-worker/pick` | `aw pick` 의 후보 설명 파일 (있으면 켜짐) |
| `AW_PICK_KEYFILE` | `~/.config/agent-worker/typesafe-key` | `aw pick key` 가 키를 저장하는 파일 |
| `AW_PICK_MIN_CONFIDENCE` | `0.5` | `aw pick` 이 띄우는 확신 하한 |
| `AW_PICK_FALLBACK` | (설명 파일의 첫 후보) | Jev 를 못 쓸 때 대신 띄울 에이전트. `none` 이면 멈춤 |
| `AW_PICK_WITHOUT` | (없음) | `aw pick` 이 늘 고르지 않을 것. `devin,codex:gpt-6-astra` 처럼 (`--without` 과 같은 문법) |
| `TYPESAFE_API_KEY` | (없음) | Jev 키. 저장한 파일보다 먼저 쓰임 (`--key` 가 그보다 먼저) |
| `TYPESAFE_DEFAULT_MODEL` / `TYPESAFE_BASE_URL` | `jev-latest` / `https://api.typesafe.ai` | `aw pick` 이 부르는 모델과 주소 |

테스트나 임시 실험은 `AW_HOME` 만 바꾸면 평소 기록과 완전히 분리됩니다.

```sh
AW_HOME=/tmp/aw-test aw run -- echo 시험
```

## 알아둘 점

**에이전트마다 고정 비용이 다릅니다.** 같은 "2+2" 질문으로 실측하면 Claude Code 는
약 32K 토큰($0.11), Antigravity CLI(Gemini 3.8 Flash)는 약 12K 토큰이었습니다.
가벼운 작업을 많이 돌릴수록 이 차이가 커집니다.

**에이전트 워커는 고정 비용이 있습니다.** Claude Code로 측정해 보면 "2+3은?" 한 줄에도
시스템 프롬프트와 컨텍스트 때문에 3만 토큰 가까이 듭니다. 워커는 **덩어리 작업**에 쓰는 게 맞고,
잘게 쪼개 많이 띄우는 건 오히려 비쌉니다. 비용은 `aw result <이름> --field total_cost_usd`로
확인할 수 있습니다(Claude Code 의 `stream-json`·`json` 결과).

**승인 프롬프트가 필요한 작업은 멈춰 있을 수 있습니다.** 비대화형으로 도구를 쓰는 에이전트는
권한을 물어볼 자리가 없습니다. `claude`라면 `--permission-mode`를 함께 넘기세요. 상태가
오래 `running`이면 `aw peek`으로 지금 도는 명령과 마지막 활동 시각을 보고, 그다음 `aw errs`를 보세요.

**`stop`은 하위 프로세스까지 끊습니다.** 프로세스 그룹째 끊고, 부모-자식 관계로 찾은 하위 프로세스도
전부 끊습니다. 에이전트는 도구 명령(테스트 러너, 빌드 등)을 새 세션으로 떼어 띄워서 그룹째 끊어도
남기 때문입니다(실측: claude, codex). `setsid`가 없는 macOS 는 perl(기본으로 있음)의 `POSIX::setsid` 로 같은
방식으로 떼어 띄웁니다. 다만 하위 프로세스가
스스로 부모와 연을 끊고 떠나 버린(데몬이 된) 경우는 찾을 수 없습니다.

**출력은 파일에 그대로 쌓입니다.** 매우 긴 작업이면 `out` 파일이 커질 수 있으니
`aw clean`으로 주기적으로 정리하세요.

## 제거

```sh
aw uninstall              # 지울 것을 보여 주고 한 번 물음
aw uninstall --dry-run    # 보여 주기만
aw uninstall --yes        # 묻지 않고 바로 (스크립트, 에이전트)
```

`aw` 가 이 컴퓨터에 남긴 것을 모두 지웁니다.

| 무엇 | 어디 | |
| --- | --- | --- |
| 워커 기록 | `~/.local/share/agent-worker` | 실행 중인 워커는 멈춥니다. `-w` 로 만든 worktree 도 지웁니다 (브랜치는 남지만 커밋하지 않은 변경은 사라짐) |
| 설정 파일 | `~/.config/agent-worker/` | 기본 옵션, 지시문, 컨텍스트 한도표, `aw pick` 설명과 키 |
| 스킬 | 에이전트마다 (`aw skill`) | `aw` 가 넣은 것만. 같은 이름의 다른 스킬은 남깁니다 |
| 실행 파일 | `~/.local/bin/aw` | 설치 위치가 다르면 `--prefix DIR` (또는 `AW_PREFIX`). 지금 돌린 `aw` 도 지웁니다 |

지울 것을 먼저 보여 주고, 터미널이면 `[y/N]` 으로 한 번 묻습니다(기본 아니오). 터미널이 아니면(에이전트, 스크립트)
묻지 못하므로 `--yes` 가 있어야 지우고, 없으면 목록만 보여 주고 코드 1 로 끝납니다. 환경변수로 옮겨 둔 파일
(`AW_HOME`, `AW_DEFAULTS` 등)은 그 위치를 따라가고, 셸 설정에 둔 그 변수들은 직접 지우라고 알려 줍니다.
저장소에서 `./uninstall.sh`(또는 `./aw uninstall`)로 돌려도 같고, 저장소의 `aw` 는 남깁니다.

## 검증

```sh
./tests/run-tests.sh
```

도움말과 코드가 어긋나지 않는지도 검사합니다(주요 항목이 개요에 들어 있는지,
개요가 60줄을 넘지 않는지, 모든 주제가 동작하는지).

임시 `AW_HOME`에서 에이전트 없이 평범한 명령으로만 돌립니다. 수명 주기, 실패·중단,
표준 입력, 인자·환경변수 보존, JSON 필드 추출, 이름 검증(경로 탈출 차단),
부모 셸이 죽어도 살아남는지, worktree 생성·정리, bash/zsh에서의 호출까지 확인합니다.
