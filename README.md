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
	Track anything with a position across millions of zones at 60 FPS.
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

## Why use QuickZone?

**The Physics Bottleneck.** Traditional zone libraries act as wrappers for Roblox's physics engine (e.g., `GetPartsInPart` or `.Touched`), binding spatial logic to collision meshes. This results in expensive geometry calculations, unpredictable overhead, low flexibility, and much worse performance as the number of zones grows.

**Clean Architecture.** By separating *what* you track (Groups), *where* you track them (Zones), and *how* you respond (Observers), QuickZone eliminates monolithic, instance-bound logic and keeps your codebase clean.

**Physics-Free Scaling.** QuickZone achieves *O(N log Z)* scaling by bypassing the physics engine in favor of pure geometric math and a custom Linear Bounding Volume Hierarchy (LBVH). Performance is driven by the number of entities, while the number of zones is virtually irrelevant.

**Agnostic.** Whether you prefer classic event-driven programming, robust lifecycle management, or zero-allocation iterators for ECS architectures, QuickZone can fit your workflow.

**Total Performance Control.** The runtime cost is in your control. A budgeted scheduler smears entity processing across frames and stops once the CPU time you allow is used up. Paired with contiguous arrays that produce virtually zero garbage collection (GC) pressure, QuickZone produces a flat, predictable performance profile.

**Unit Tested.** A rigorous unit testing suite ensures stable and predictable behavior across all systems.

## What it offers
- **Endless Scale**: The number of zones barely affects per-frame cost, because each lookup walks the LBVH in *O(log Z)*. Maintain 60 FPS even with over a million zones in your game.
- **Track Anything**: Track Players, BaseParts, Models, Attachments, Bones, Cameras, or even custom tables. If it has a position, QuickZone can track it.
- **Budgeted Scheduler**: Set a frame budget (e.g., 1ms) to keep entity processing from causing lag spikes. Workloads are smeared across frames to maintain a flat, predictable performance profile.
- **Shape Support**: Built-in for Blocks, Balls, Cylinders, Wedges and CornerWedges without relying on physics collision meshes. MeshParts and Unions are supported through their collision geometry.
- **Declarative Lifecycles**: Replace event-based logic with the observe pattern for declarative logic. There is no need to manually track `onEnter` and `onExit` states.
- **Decoupled Architecture**: Separate where tracking happens (Zones) from who is being tracked (Groups) and how the system responds (Observers). Bind complex behaviors to groups of entities with zero boilerplate.
- **ECS-Ready**: Built-in support for zero-allocation iterators and deterministic manual stepping, making it a perfect fit for ECS architectures and data-oriented workflows.
- **Minimal GC Pressure**: The spatial update loop reuses its arrays and tree nodes instead of allocating new tables, so QuickZone produces virtually zero garbage and avoids memory-related stutters.
- **Dynamic Zones**: Use moving zones at very little cost. QuickZone maintains separate Static and Dynamic LBVHs for maximum efficiency.

## Benchmarks

Milliseconds of CPU per frame with 500 moving entities. At 60 FPS, a whole frame has 16.7 ms.

| Zones | QuickZone | SimpleZone | ZonePlus |
| --- | --- | --- | --- |
| 1,000 | **0.24** | 1.11 | 17.7 |
| 10,000 | **0.37** | 12.2 | out of memory |
| 1,000,000 | **1.08** | — | — |
| 4,000,000 | **2.45** | — | — |

Measured in Roblox Studio with QuickZone 1.6.0, SimpleZone and ZonePlus 3.2.0, median of 3 to 5 runs.

## How it works

QuickZone separates where you track (Zones), who you track (Groups) and how you respond (Observers). An observer subscribes to groups and attaches to zones, and the scheduler checks its entities within the frame budget you set.

<p align="center">
	<img src="docs/topology_quickzone.png" alt="Zones, Groups and Observers: observers attach to zones and subscribe to groups, and fire onEnter, observe and onExit" width="740" />
</p>

## Installation

**Wally:** add QuickZone to your `wally.toml`.

```toml
[dependencies]
QuickZone = "ldgerrits/quickzone@1.6.0"
```

**roblox-ts:** `npm i @rbxts/quickzone`

**Manually:** download the `.rbxm` from [Releases](https://github.com/LDGerrits/QuickZone/releases) and drag it into ReplicatedStorage.

## Usage

An anti-gravity zone for the local player, using the lifecycle approach:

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

The [documentation](https://LDGerrits.github.io/QuickZone/) covers the event-driven and polling approaches, and the full API.

## Contributing

Pull requests are welcome!
Read the [contribution guidelines](CONTRIBUTING.md) to set up your local environment, run tests, and submit code changes.

## License

QuickZone is released under the [MIT License](LICENSE.md).
