# nomad-offline-materials

Test repository for Orthodox NOMAD repository retrieval.

It mirrors the layout of the signed `cm-package` closely enough to exercise the
real retrieval path: nested paths, a `collections/` namespace, many small files
and exact SHA-256 digests taken from the signed package manifests.

## Layout

| Folder | Contents |
|---|---|
| `packages/dependencies/` | 71 Ubuntu/Docker `.deb` packages |
| `packages/installer/` | `compose.yaml`, install/load scripts, packaging public key |
| `content/` | ZIM, Kolibri channel, Calibre books, Jellyfin media, Ollama helpers, Translate models, notes |
| `collections/` | sample materials (PDF, EPUB, image, video, note) |

## Listings

The app does not download a listing. Paste one of these files into
**Collect â†’ Repository (URL)** and set the base URL.

| File | Use |
|---|---|
| `listing-packages.json` | role `project`, everything except collections |
| `listing-collections.json` | role `collections` |
| `listing.json` | both roles combined (a `project` job will refuse the collection items) |
| `listing-tars.json` | role `project`, for the release assets (flat paths) |

## Base URLs

- Git files: `https://raw.githubusercontent.com/TryingToMakeSense/nomad-offline-materials/main`
- Release assets: `https://github.com/TryingToMakeSense/nomad-offline-materials/releases/download/v1`

The app builds each artifact URL as `<base>/<path>`, so these bases must match
the real repository and tag.

## Not in this repository

GitHub rejects files over 100 MiB in git history, so container images are
published as release assets (up to 2 GiB each) instead. `ollama_ollama_0.33.3.tar`
is 3.45 GiB and exceeds even that limit; see `HOSTING.md` in the build workspace.

## Digests

Every listed digest was copied from the signed `payload.sha256` /
`installer.sha256` and re-verified against the staged bytes
(`Toolkit/scripts/build_repo_listing.py repo --verify`).
