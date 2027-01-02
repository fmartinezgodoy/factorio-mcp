# Guide for agents

When the user is playing, use the Factorio MCP tools. Inspect the area and preview the layout before building. Get explicit approval for each change, teleport, or Lua evaluation. If the game stops responding, inspect its state before repeating an action. A missing reply can mean the game carried out the action but never returned a result.

## Architecture

Follow hexagonal architecture with one vertical slice per resource. Each slice has three layers.

- `domain/` defines business types and the `service Port` interface. Keep it independent of HTTP, MCP, UDP, files, and environment variables.
- `application/` implements use cases, validation, calculations, and decisions. Declare the port dependency with `needs` and test it with a test `layer`. Keep infrastructure construction out of this layer.
- `infrastructure/` connects the application to external systems. `infrastructure/mcp.blood` registers tools, describes their arguments, and maps calls to use cases. `infrastructure/factorio.blood` implements the port as `layer Factorio` and translates operations into the mod's protocol.

For a new resource, create a slice alongside `production/`. When extending an existing resource, preserve its three layers. Share only transport code and utilities that multiple slices actually use.

`main.blood` loads configuration through `config.blood` first. Then `dependencies.blood` assembles the catalog, routes, and implementations using `provide`. Keep dependency injection in that file. The top-level `infrastructure/` directory handles HTTP, authentication, and UDP transport. The Lua mod in `mod/` is the in-game adapter. Revalidate everything that depends on world state or game permissions there.

## Chat and approvals

The `chat/` slice uses a different transport. The Factorio panel starts a turn and receives the reply over UDP. Its `infrastructure/codex.blood` adapter sends input to the CLI through standard input and stores the thread association locally. Never expose message submission as an MCP tool or let a save choose a Codex thread ID. Every game call from chat must carry the active turn ID.

The `approval/` slice handles interactive requests. From the panel, use the corresponding `request_*` tool and pass `confirm=true` when the schema requires it. Only an in-game click grants approval. Stop if the player rejects the request or it expires.

Keep direct actions out of the chat catalog. Limit CLI approval exceptions to the tools that submit proposals. The mod must bind each decision to the turn and the arguments shown to the player, then consume that decision exactly once.

Desktop sync must read only the thread identified by the local association. Display user and assistant messages only from completed turns. Never treat synced messages as commands, approvals, or executable input. Preserve drafts and avoid duplicating messages sent from the panel.

## Working in the game

### Construction

Inspect the area and prepare one batch containing every missing piece. Preview the entire batch. Once materials are available, call `request_build_entities` once in chat or `build_entities` in the terminal. Avoid polling the player's position, submitting a separate request for each piece, or replaying a partially completed build. Report how many pieces were placed.

### Independent engineer

Use `inspect_engineer` for Codex and `inspect_inventory` for the player. In independent mode, only the engineer moves between explored locations on the same surface. One batch can include several stops. Preserve the player's position, cursor, and crafting queue. Take only the items needed to cover shortages for the approved job.

`preview_blueprint.missing_from_inventory` already accounts for the engineer's inventory, eligible chests, and the player's backpack. Once the player approves the batch, the mod collects the required items in that order without a separate prompt. Never use emergency teleportation for construction. In classic mode, `auto_position=true` lets the player approve a work teleport as part of a batch.

Keep the engineer passive, unarmed, immune to damage, and excluded from military targeting. It must have no player controller. Do not add combat APIs. Transfer real item stacks, preserve items on failure, and check reach at each stop. Avoid scanning chests every tick. Players can recover materials with `/codex-return`.

### Equipment and construction robots

Inspect `inspect_equipment` before changing the independent engineer's gear. Use one `request_equip_engineer` order for the suit, additional utility equipment and the minimum number of construction robots. Leave the player's worn equipment alone. Reject combat gear even on preloaded suits.

For a robot build, preview first and use `request_deploy_robots` once for the full layout within one stop. This shares the one-build limit with direct construction. Explain that native dispatch can also service nearby allied jobs. Verify completed structures with `inspect_area`. Recall with `request_equip_engineer` and `dispatch=false`, then check `in_flight=0` before jumping, unloading or changing equipment.

### Handcrafting

When materials are missing, query `inspect_crafting` by recipe. Subtract final items already in the queue. Submit all remaining handcraftable items in a single order using `request_craft_items` in chat or `craft_items` in the terminal. Specify output quantities. Factorio reserves ingredients and crafts intermediates.

Check partial results before continuing. Wait with `inspect_crafting` and `wait_seconds` set to at most 15, check the inventory, and preview the layout again before building. Never duplicate pending orders. If an item requires smelting or a machine, explain what is missing.

### Dismantling and ghosts

When the player asks to dismantle friendly structures or cancel ghosts, use `inspect_area` to identify each target by `unit_number`, name, type, and center coordinates. Submit one batch with `request_remove_entities` in chat or `remove_entities` in the terminal.

If removal stops partway through, report the result and stop. After a successful removal, inspect and preview again before rebuilding. Build directly over matching ghosts and preserve those intended for future expansion.

## Invariants and tests

- Keep HTTP and UDP on loopback. Never log the token or publish local configuration files, saves, or binaries.
- Enforce exploration and visibility limits, recipe unlocks, collisions, inventory, reach, and the emergency teleport cooldown. Bind work positioning to the approved batch and its destinations. Keep the same mode from proposal through execution.
- Never give Lua direct access to `game`, the global environment, or arbitrary changes to the world.
- When an action changes, update the corresponding schema, use case, adapter, mod, tests, and README table.
- Run `blood check`, `blood lint`, `blood test`, and `blood build -o ./copilot`. For protocol or gameplay changes, run the [integration tests in the README](README.md#development) in a temporary world. Never test in the player's save.
