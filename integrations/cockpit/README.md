# Imagination Studio in AI Toolbox Cockpit — experimental backend patch

A version-pinned patch that adds an **Imagination Studio** backend to
[AI Toolbox Cockpit](https://github.com/kyuz0/ai-toolbox-cockpit), pinned to
cockpit revision `4424ccff6a4e0d842315723c731ce259fb883da7`.

**Status: experimental.** The backend has never run on hardware: its command
builders and catalog records are tested (below), its runtime behaviour is not.
The supported integration path until then is the standalone container path in
[docs/strix-halo-container.md](../../docs/strix-halo-container.md). Do not
present Cockpit's existing ComfyUI panel as Studio integration: it launches an
independent server and bypasses the Studio's scheduling, queue and memory
guards.

## Why a patch

Cockpit's [architecture contract](https://github.com/kyuz0/ai-toolbox-cockpit/blob/4424ccff6a4e0d842315723c731ce259fb883da7/docs/ARCHITECTURE.md)
requires a registered Python backend — backend-owned panels, a pure command
builder, schema and catalog records, command-policy tests — and documents no
hook for an external executable. There is no way to add the Studio without
changing cockpit's source, so the change ships as a reviewable patch applied
to a separate cockpit checkout. It never touches an installed Cockpit.

## What the backend does

- **Server panel** (`backends/studio/server.py`): pull / start / stop / status
  for the Studio container. Every action shows the generated command and
  requires confirmation (Cockpit's operation boundary). The commands come from
  a pure builder (`backends/studio/runner.py`): digest-pinned image only (a
  tag-only reference is refused), `/dev/kfd` + `/dev/dri` from the runtime
  profile with `--group-add keep-groups`, the four persistent mounts (models,
  hf-cache, studio, prefix), and one published port — **18081** by default.
  **Publish** accepts `loopback` (default), `lan` (all interfaces), or an exact
  host IPv4 address. **Save Settings** remembers the bind, port and data root.
  For a custom DNS name, enter the hostname in **Allowed DNS names** (for
  example, `studio.example.invalid`, without `http://` or a port). Save and
  restart Studio, then open `http://studio.example.invalid:18081`. This allows
  the name without changing the bind address or bypassing the access key.
  The key is in `studio/access-key` under your configured data root.
  To enable the Agent tab on the DNS URL, enter the same name in **Agent
  access hostname**, save and restart Studio. This additionally requires the
  access key for Agent requests over that hostname.
- **Models panel** (`backends/studio/models.py`): the Studio's model trees
  (including image, H3/Ref2VA, Library, music, voice, and sound bundles) as catalog records
  with pinned repository revisions and measured byte sizes — a first-class
  panel, not an informational list. **Download / Repair** fetches whatever of a
  tree is missing on the host with Cockpit's own `hf`, into the models folder
  the container bind-mounts (so no container needs to be running), after a
  disk-space estimate and a confirmation that previews the exact command. Local
  presence, size mismatches and free space are shown; licence terms with each
  record.
  Set **Models directory** to a folder on your larger drive and choose
  **Save Paths**. The displayed destination and free space will update.
  On the next start, Studio mounts that directory at `/data/models`, while
  projects and the access key stay under **Data root**. Existing model files
  stay where they are; copy them to the new directory or use **Download /
  Repair**. Clear the field and save to use `<Data root>/models` again.
  A bundle downloads its missing prerequisites too. Restart Studio once after
  all downloads so the container activates the files. The
  [feature setup checklist](../../docs/strix-halo-container.md#feature-setup-checklist)
  maps each feature to its bundle and lists the remaining optional setup.
  [Audio-driven takes](../../docs/strix-halo-container.md#audio-driven-takes)
  use the Studio image's existing FastH3 bundle and local queue. Update the
  image digest in Cockpit to pick up the feature.
- **Catalog**: one toolbox record on the `strix-halo` platform
  (`strix-halo-studio-container`, runtime profile `amd-rocm-keep-groups`,
  experimental maturity) and a `studio` section in `models.json`. The
  catalog's import script preserves the curated studio section.
- **Tests** (`tests/test_studio_commands.py`): exact command assertions, the
  refusals, the model-record validation, local inventory states, the host-side
  download/repair commands, and the catalog loading. A headless panel test
  (`tests/test_app.py`) drives the model panel under Cockpit's own Textual
  harness to confirm the download previews and gates on the exact command. They
  run against the patched checkout, with no container started (Cockpit's
  testing rule: runtime behaviour belongs on the remote GPU systems).

## Install

```bash
# Into an existing checkout at the pinned revision (clean tree required):
integrations/cockpit/install.sh /path/to/ai-toolbox-cockpit

# Or let it clone the pinned revision into ./cockpit-studio:
integrations/cockpit/install.sh
```

The installer verifies the checkout is at the pinned revision, applies
`patches/0001-add-the-imagination-studio-backend.patch` with `git am`, and
runs the backend's tests when a Python environment with cockpit's dependencies
is available (it prints the command when it is not).

## Update an existing patched checkout

From the Studio repository on the Strix Halo host, stop Studio in Cockpit
and quit Cockpit. Then run:

```bash
git pull --ff-only
integrations/cockpit/remove.sh ./cockpit-studio
integrations/cockpit/install.sh ./cockpit-studio
```

An editable install uses the updated checkout on the next launch. For a
non-editable pipx install, run `pipx install --force ./cockpit-studio` again.

If the old patch left a Studio container behind, inspect its state:

```bash
podman ps -a --filter 'name=^imagination-studio-strix$'
```

Once you've confirmed it's the old, stopped Studio container, remove it once
with `podman rm imagination-studio-strix`. The host data folders are retained.
New containers remove themselves on exit, freeing the name for the next Start.

## Remove

```bash
integrations/cockpit/remove.sh /path/to/ai-toolbox-cockpit
```

It resets a checkout whose tip is the patch commit back to the pinned
revision, and otherwise reverses the patch with `git am -R`.

## Updating the pin

The patch applies to one cockpit revision only. To move it: rebase the patch
onto the new revision, run the backend's tests and cockpit's suite, and review
the catalog diff — cockpit's catalog is strict by design (a record that does
not validate stops cockpit's startup with a `CatalogError`).

## Validation status

| Level | State |
|---|---|
| Command builders, catalog records, model validation, download/repair commands | tested against the pinned checkout, no container started |
| Model panel render + download confirm/repair flow | headless Textual test (`tests/test_app.py`), no container started |
| Cockpit's own suite with the patch | run against the pinned checkout |
| The panel in a live Cockpit TUI | not run — needs a cockpit environment |
| The container on Strix Halo hardware | not run — see docs/strix-halo-container.md, GPU validation |
