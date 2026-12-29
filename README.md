# setup-toolcache

Prepares a tool cache directory on the runner and computes a stable cache key
from your tool versions file. Use the outputs with your workflow's own cache
step so tool downloads are reused between runs.

The action makes no network calls and does not restore or save a cache itself.

## Usage

```yaml
steps:
  - uses: actions/checkout@v4

  - id: toolcache
    uses: nm-sandbox/setup-toolcache@v1

  # Use the outputs with whichever cache step your workflow already has.
  - name: Show cache settings
    run: |
      echo "dir: ${{ steps.toolcache.outputs.cache-dir }}"
      echo "key: ${{ steps.toolcache.outputs.cache-key }}"
```

## Inputs

| Name | Default | Description |
| --- | --- | --- |
| `versions-file` | `.tool-versions` | File that pins tool versions, relative to the workspace. |
| `cache-dir` | `RUNNER_TOOL_CACHE`, else `RUNNER_TEMP/toolcache` | Directory to use as the tool cache. |
| `key-prefix` | `toolcache` | Prefix for the generated cache key. Letters, digits, `.`, `_` and `-` only. |

## Outputs

| Name | Description |
| --- | --- |
| `cache-dir` | Absolute path of the prepared tool cache directory. |
| `cache-key` | `<prefix>-<os>-<arch>-<hash of versions file>`. |
| `versions-found` | `true` when the versions file exists, otherwise `false`. |

The action also exports `TOOLCACHE_DIR` for later steps in the same job.

## Behaviour

- If the versions file is missing, the action logs a warning and uses `none`
  in place of the hash. It does not fail the job.
- If the cache directory cannot be created or written, the action fails with
  an error annotation.

## Requirements

A Linux or macOS runner with `bash` and either `sha256sum` or `shasum`.
