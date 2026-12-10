# Shared workflows

Reusable workflows and actions for the project repositories in this organization. Every project repository calls them from its own `ci.yml`, `release.yml`, and `bump-openshell.yml`, so a fix here reaches every project without a pull request to each one.

## Reusable workflows

| Workflow | What it does | Caller permissions |
| --- | --- | --- |
| `dco.yml` | Requires a `Signed-off-by` trailer from the author of every commit in a pull request. | `contents: read` |
| `extension-ci.yml` | Checks `proto/` against the pinned OpenShell release, runs `make check`, and runs the compatibility check. | `contents: read` |
| `extension-release.yml` | Computes the next `vX.Y.N`, builds the image, runs the compatibility check against that image, pushes it to `ghcr.io`, and creates the tag and GitHub release. | `contents: write`, `packages: write` |
| `bump-openshell.yml` | Pins a new OpenShell release, syncs `proto/`, opens a pull request, and dispatches `ci.yml` on its branch. | `contents: write`, `pull-requests: write`, `actions: write` |

## Actions

| Action | What it does |
| --- | --- |
| `actions/dco` | The DCO check behind `dco.yml`. |
| `actions/protos` | Checks or syncs `proto/` against `.openshell-version`. |
| `actions/compat` | Runs the project's image against released OpenShell binaries, then the project's `test/compat.sh`. |
| `actions/next-version` | Prints the next `vX.Y.N` from `.openshell-version` and existing tags. |

## Project repository contract

A project is one repository built around one use case. It can hold several extensions, such as a supervisor middleware and a gateway interceptor, in any mix of languages. The workflows build one image per repository and start it with one port, so today that image serves every extension from one gRPC server, and `deploy/registration.toml` registers each one.

The workflows expect these files at the root of a project repository:

| File | Purpose |
| --- | --- |
| `extension.toml` | `name`, and the gRPC `port` the container serves. |
| `.openshell-version` | The OpenShell release the project builds and tests against. Its minor line sets the project's version line. |
| `proto/` | Protos copied from that release by `actions/protos/protos.sh`. |
| `Makefile` | A `check` target that lints and tests. CI installs uv when the repository has a `uv.lock`, and Rust from `rust-toolchain.toml`. |
| `Dockerfile` | Builds the image. It accepts a `VERSION` build argument. |
| `deploy/registration.toml` | The gateway registration, with `${ENDPOINT}` for the service address. |
| `test/compat.sh` | Checks that run against a released gateway. `actions/compat/compat.sh` documents its environment. |
| `.github/CODEOWNERS` | `*` owned by the project's maintainers team, and `/.github/` owned by `core-maintainers`. |

## Who reviews CI changes

Every job runs on the organization's runners, under its Actions policy, and the release job holds a token that can push images and create releases. So core maintainers review every change under `.github/` in a project repository: the workflows that call these, and `CODEOWNERS` itself. The project's maintainers review everything else.

That review only protects what the workflow files control: triggers, permissions, runners, timeouts, and which actions run. Jobs also run the project's own code (`make check`, the `Dockerfile`, `test/compat.sh`), which its maintainers own. So these workflows keep tokens away from that code:

- CI jobs get a read-only token, and `actions/checkout` does not keep it in `.git/config`.
- The release builds and checks the image in a job with a read-only token. A separate publish job holds the write token, pushes the saved image, and runs none of the project's code.

## Running the scripts locally

Clone this repository next to the project and run the scripts from the project's directory:

```shell
../workflows/actions/protos/protos.sh          # sync proto/ to .openshell-version
../workflows/actions/compat/compat.sh          # compatibility check against .openshell-version
OPENSHELL_VERSION=0.1.10 ../workflows/actions/compat/compat.sh
```

## Pinning

Callers use `@main`, and these workflows call their actions at `@main`. A tagged release of this repository would need its workflows to call actions at the same tag.
