# ashes-of-heaven-ci

Builds Unreal Engine for Windows and for Mac from Epic's source, so that
[Ashes of Heaven](https://github.com/sarollahi/AshesOfHeaven) can be built for both on GitHub.

There is no game code here, and no engine code either. Epic's source and the finished engine are in
private repositories that only their owner can open, because only people who have accepted the
Unreal Engine licence may have them. Nothing of them may get into the logs, the caches or the
artifacts of this repository: those are public.

## How it works

Epic offers its engine ready-made for Linux, but not for Windows or Mac. The free machines have
four cores and stop after six hours, which is not enough to build it in one go. So `engine.yml`
(Windows) and `engine-mac.yml` build for five hours, put what is finished into the private store and
start the next part on a new machine, until the engine is complete. That is needed once for every version of the engine.

The Mac engine runs on Intel, like the free machine it is made on, and makes games for Apple's own
processors.

| File | What it does |
|---|---|
| `engine/get-source.sh` | fetches Epic's source and the files it depends on |
| `engine/limited.ps1` | runs a build, shows how far it is and stops it when its time is over |
| `engine/squeeze.ps1` | makes room on a full Windows drive: big files of the build are stored compressed |
| `engine/keep.sh` | puts the finished pieces into the private store and gets them back |
| `engine/pieces.py` | tells what the build has made from what was there before |
| `.github/workflows/game.yml` | builds the game with a finished engine, makes its installer and tries that |
| `.github/workflows/self-test.yml` | tries these scripts without the engine |

## The token

`ENGINE_TOKEN` is a secret of the environment `engine`, which only the branch `main` can use. It is
a fine-grained personal access token:

- resource owner `AA-Box`, only the repositories `UnrealEngine` and `ashes-of-heaven-engine`
- repository permission **Contents: Read and write**, nothing else

Never add a `pull_request` trigger here.
