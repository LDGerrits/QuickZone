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
	<a href="https://github.com/LDGerrits/QuickZone/releases"><img alt="Release" src="https://img.shields.io/github/v/release/LDGerrits/QuickZone?include_prereleases&style=flat-square&label=release" /></a>
	<a href="https://www.npmjs.com/package/@rbxts/quickzone"><img alt="npm" src="https://img.shields.io/npm/v/@rbxts/quickzone?style=flat-square&label=npm" /></a>
	<a href="https://LDGerrits.github.io/QuickZone/"><img alt="Documentation" src="https://img.shields.io/badge/docs-website-blueviolet?style=flat-square" /></a>
	<a href="LICENSE.md"><img alt="License" src="https://img.shields.io/github/license/LDGerrits/QuickZone?style=flat-square" /></a>
	<a href="https://github.com/LDGerrits/QuickZone/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/LDGerrits/QuickZone?style=flat-square&logo=github" /></a>
	<a href="https://luau.org"><img alt="Luau" src="https://img.shields.io/badge/Luau-00A2FF?style=flat-square&logo=luau&logoColor=white" /></a>
	<a href="https://roblox-ts.com"><img alt="roblox-ts" src="https://img.shields.io/badge/roblox--ts-3178C6?style=flat-square&logo=typescript&logoColor=white" /></a>
</p>
<!--moonwave-hide-before-this-line-->

## Why QuickZone?

Most zone libraries are built on Roblox's physics engine (`GetPartsInPart`, `.Touched`), so every zone you add makes them slower. QuickZone doesn't use physics at all.

<table>
	<tr>
		<td width="50%" valign="top">
			<b>Millions of zones</b><br />
			QuickZone finds zones with plain geometry and a bounding volume hierarchy, so each lookup is <i>O(log Z)</i>. The cost follows the entities you track, not the number of zones.
		</td>
		<td width="50%" valign="top">
			<b>Track anything</b><br />
			Players, BaseParts, Models, Attachments, Bones, Cameras or your own tables. If it has a position, QuickZone can track it.
		</td>
	</tr>
	<tr>
		<td width="50%" valign="top">
			<b>Real shapes, even moving</b><br />
			A zone takes its part's shape: blocks, balls, cylinders and wedges, and MeshParts and Unions too. Zones can move with their parts at very little cost.
		</td>
		<td width="50%" valign="top">
			<b>A frame budget you set</b><br />
			Give QuickZone 1 ms and it spreads the work across frames. The update loop makes virtually no garbage, so zone checks don't cause lag spikes or GC stutters.
		</td>
	</tr>
	<tr>
		<td width="50%" valign="top">
			<b>Your style</b><br />
			Events with <code>onEnter</code> and <code>onExit</code>, lifecycles with <code>observe</code>, or zero-allocation iterators and manual stepping for ECS.
		</td>
		<td width="50%" valign="top">
			<b>Clean architecture</b><br />
			Zones say where, Groups say who, and Observers say how. Bind behaviour to whole groups of entities with no boilerplate.
		</td>
	</tr>
</table>

## Benchmarks

Milliseconds of CPU per frame with 500 moving entities.

| Zones     | QuickZone | SimpleZone | ZonePlus |
| --------- | --------- | ---------- | -------- |
| 1,000     | **0.24**  | 1.11       | 17.7     |
| 10,000    | **0.37**  | 12.2       | ✗        |
| 1,000,000 | **1.08**  | ✗          | ✗        |
| 4,000,000 | **2.45**  | ✗          | ✗        |

✗ means the library can't handle that many zones: ZonePlus runs out of memory, and SimpleZone gets slower with every zone it has. QuickZone held 60 FPS in every row.

Measured in Roblox Studio with QuickZone 1.6.0-beta.1, SimpleZone and ZonePlus 3.2.0, median of 3 to 5 runs.

## How it works

QuickZone separates where you track (Zones), who you track (Groups) and how you respond (Observers). An observer subscribes to groups and attaches to zones, and the scheduler checks its entities within the frame budget you set. Each entity is checked as one point: a part's centre, a model's pivot, or an attachment's position.

<p align="center">
	<img src="docs/topology_quickzone.png" alt="Zones, Groups and Observers: observers attach to zones and subscribe to groups, and fire onEnter, observe and onExit" width="740" />
</p>

## Installation

**Wally:** add QuickZone to your `wally.toml`.

```toml
[dependencies]
QuickZone = "ldgerrits/quickzone@1.6.0-beta.1"
```

**roblox-ts:** `npm i @rbxts/quickzone@1.6.0-beta.1`

**Creator Store:** get the [QuickZone model](https://create.roblox.com/store/asset/96553484189609/QuickZone) and insert it from the Toolbox into ReplicatedStorage.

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

The [usage guide](https://LDGerrits.github.io/QuickZone/docs/usage) covers the event-driven and polling approaches, and the [API reference](https://LDGerrits.github.io/QuickZone/api/QuickZone) lists everything else.

## Contributing

Pull requests are welcome! Read the [contribution guidelines](CONTRIBUTING.md) to set up your local environment, run tests, and submit code changes.

## License

QuickZone is released under the [MIT License](LICENSE.md).
