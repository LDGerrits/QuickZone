<p align="center">
	<a href="https://LDGerrits.github.io/QuickZone/">
		<img src="docs/logo.svg" alt="QuickZone logo" width="140" />
	</a>
</p>
<h1 align="center">QuickZone</h1>
<p align="center">
	<strong>A high-performance, physics-free spatial query library for Roblox.</strong>
</p>
<p align="center">
	Track players, parts and anything with a position across a million zones, and stay at 60 FPS.
</p>
<p align="center">
	<a href="https://github.com/LDGerrits/QuickZone/releases"><img alt="Release" src="https://img.shields.io/github/v/release/LDGerrits/QuickZone?style=flat-square&label=release" /></a>
	<a href="https://www.npmjs.com/package/@rbxts/quickzone"><img alt="npm" src="https://img.shields.io/npm/v/@rbxts/quickzone?style=flat-square&label=npm" /></a>
	<a href="https://LDGerrits.github.io/QuickZone/"><img alt="Documentation" src="https://img.shields.io/badge/docs-website-blueviolet?style=flat-square" /></a>
	<a href="LICENSE.md"><img alt="License" src="https://img.shields.io/github/license/LDGerrits/QuickZone?style=flat-square" /></a>
	<a href="https://github.com/LDGerrits/QuickZone/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/LDGerrits/QuickZone?style=flat-square&logo=github" /></a>
	<a href="https://luau.org"><img alt="Luau" src="https://img.shields.io/badge/Luau-00A2FF?style=flat-square&logo=luau&logoColor=white" /></a>
	<a href="https://roblox-ts.com"><img alt="roblox-ts" src="https://img.shields.io/badge/roblox--ts-3178C6?style=flat-square&logo=typescript&logoColor=white" /></a>
</p>
<!--moonwave-hide-before-this-line-->

## Why QuickZone?

- **No physics engine** — Zone libraries built on `GetPartsInPart` or `.Touched` tie your logic to collision meshes, and their cost grows with every zone you add. QuickZone uses plain geometry and a Linear Bounding Volume Hierarchy (LBVH) instead, so it scales as *O(N log Z)*: the number of entities drives the cost, and the number of zones barely matters.
- **Clean architecture** — Groups say *what* you track, Zones say *where*, and Observers say *how* you respond. No monolithic, instance-bound zone objects.
- **Your workflow** — Use events, declarative lifecycles, or zero-allocation iterators for ECS. QuickZone fits all three.
- **Predictable cost** — A budgeted scheduler spreads work across frames and stops at the CPU time you allow, and the update loop produces virtually no garbage.
- **Tested** — A unit test suite covers every system.

| 500 entities, 10,000 zones | QuickZone | ZonePlus | SimpleZone | QuickBounds |
| --- | --- | --- | --- | --- |
| FPS | **59.25** | 3.84 | 5.53 | 58.95 |
| Events/s | **643** | 627 | 519 | 328 |
| Memory (MB) | 18.57 | 4230 | 99.79 | **17.62** |

See the [benchmarks](https://LDGerrits.github.io/QuickZone/docs/intro#performance-benchmarks) for the setup and an entity-heavy test.

## Installation

With Wally, add QuickZone to your `wally.toml`:

```toml
[dependencies]
QuickZone = "ldgerrits/quickzone@1.6.0"
```

For roblox-ts, run `npm i @rbxts/quickzone`. Or download the `.rbxm` from [Releases](https://github.com/LDGerrits/QuickZone/releases) and drop it into ReplicatedStorage.

## Quick start

Lower the gravity for the local player inside every part tagged `AntiGravity`:

```lua
local QuickZone = require(game.ReplicatedStorage.QuickZone)
local Zone, Group, Observer = QuickZone.Zone, QuickZone.Group, QuickZone.Observer

local observer = Observer.new({
	groups = { Group.localPlayer() },
	zones = { Zone.fromTag('AntiGravity') },
})

observer:observe(function(player, zone)
	local hrp = player.Character and player.Character:FindFirstChild('HumanoidRootPart')
	if not hrp then return end

	local force = Instance.new('BodyForce')
	force.Force = Vector3.new(0, hrp.AssemblyMass * workspace.Gravity * 0.6, 0)
	force.Parent = hrp

	-- Runs when the player leaves the zone
	return function()
		force:Destroy()
	end
end)
```

The [usage guide](https://LDGerrits.github.io/QuickZone/docs/usage) covers the event-driven and polling styles.

## Features

- **Endless Scale**: The number of zones barely affects per-frame cost, because each lookup walks the LBVH in *O(log Z)*. Maintain 60 FPS even with over a million zones in your game.

- **Track Anything**: Track Players, BaseParts, Models, Attachments, Bones, Cameras, or even custom tables. If it has a position, QuickZone can track it.

- **Budgeted Scheduler**: Set a frame budget (e.g., 1ms) to keep entity processing from causing lag spikes. Workloads are smeared across frames to maintain a flat, predictable performance profile.

- **Shape Support**: Built-in for Blocks, Balls, Cylinders, Wedges and CornerWedges without relying on physics collision meshes. MeshParts and Unions are supported through their collision geometry.

- **Declarative Lifecycles**: Replace event-based logic with the observe pattern for declarative logic. There is no need to manually track `onEnter` and `onExit` states.

- **Decoupled Architecture**: Separate where tracking happens (Zones) from who is being tracked (Groups) and how the system responds (Observers). Bind complex behaviors to groups of entities with zero boilerplate.

- **ECS-Ready**: Built-in support for zero-allocation iterators and deterministic manual stepping, making it a perfect fit for ECS architectures and data-oriented workflows

- **Minimal GC Pressure**: The spatial update loop reuses its arrays and tree nodes instead of allocating new tables, so QuickZone produces virtually zero garbage and avoids memory-related stutters.

- **Dynamic Zones**: Use moving zones at very little cost. QuickZone maintains separate Static and Dynamic LBVHs for maximum efficiency.

## Contributing

Pull requests are welcome!
Read the [contribution guidelines](CONTRIBUTING.md) to set up your local environment, run tests, and submit code changes.

## License

See the [licence](LICENSE.md) for details.
