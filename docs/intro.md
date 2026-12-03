---
sidebar_position: 1
---

# Introduction

## Why use QuickZone?

**The Physics Bottleneck.** Traditional zone libraries act as wrappers for Roblox's physics engine (e.g., `GetPartsInPart` or `.Touched`), binding spatial logic to collision meshes. This results in expensive geometry calculations, unpredictable overhead, low flexibility, and much worse performance as the number of zones grows. 

**Clean Architecture.** By separating *what* you track (Groups), *where* you track them (Zones), and *how* you respond (Observers), QuickZone eliminates monolithic, instance-bound logic and keeps your codebase clean. 

**Physics-Free Scaling.** QuickZone achieves *O(N log Z)* scaling by bypassing the physics engine in favor of pure geometric math and a custom Linear Bounding Volume Hierarchy (LBVH). Performance is driven by the number of entities, while the number of zones is virtually irrelevant.

**Agnostic.** Whether you prefer classic event-driven programming, robust lifecycle management, or zero-allocation iterators for ECS architectures, QuickZone can fit your workflow.

**Total Performance Control.** The runtime cost is in your control. A budgeted scheduler smears entity processing across frames and stops once the CPU time you allow is used up. Paired with contiguous arrays that produce virtually zero garbage collection (GC) pressure, QuickZone produces a flat, predictable performance profile.

**Unit Tested.** A rigorous unit testing suite ensures stable and predictable behavior across all systems.

:::info Point-Based Detection
QuickZone uses point-based detection. It checks if a specific point (e.g., the center of a Part, the position of an Attachment, or the Pivot of a Model) is inside a zone's boundary.
:::

---

## Core Features

- **Endless Scale**: The number of zones barely affects per-frame cost, because each lookup walks the LBVH in *O(log Z)*. Maintain 60 FPS even with over a million zones in your game.

- **Track Anything**: Track Players, BaseParts, Models, Attachments, Bones, Cameras, or even custom tables. If it has a position, QuickZone can track it.

- **Budgeted Scheduler**: Set a frame budget (e.g., 1ms) to keep entity processing from causing lag spikes. Workloads are smeared across frames to maintain a flat, predictable performance profile.

- **Shape Support**: Built-in for Blocks, Balls, Cylinders, Wedges and CornerWedges without relying on physics collision meshes. MeshParts and Unions are supported through their collision geometry.

- **Declarative Lifecycles**: Replace event-based logic with the observe pattern for declarative logic. There is no need to manually track `onEnter` and `onExit` states.

- **Decoupled Architecture**: Separate where tracking happens (Zones) from who is being tracked (Groups) and how the system responds (Observers). Bind complex behaviors to groups of entities with zero boilerplate.

- **ECS-Ready**: Built-in support for zero-allocation iterators and deterministic manual stepping, making it a perfect fit for ECS architectures and data-oriented workflows.

- **Minimal GC Pressure**: The spatial update loop reuses its arrays and tree nodes instead of allocating new tables, so QuickZone produces virtually zero garbage and avoids memory-related stutters.

- **Dynamic Zones**: Use moving zones at very little cost. QuickZone maintains separate Static and Dynamic LBVHs for maximum efficiency.

---

## Performance Benchmarks

Milliseconds of CPU per frame with 500 moving entities.

| Zones     | QuickZone | SimpleZone | ZonePlus |
| --------- | --------- | ---------- | -------- |
| 1,000     | **0.24**  | 1.11       | 17.7     |
| 10,000    | **0.37**  | 12.2       | ✗        |
| 1,000,000 | **1.08**  | ✗          | ✗        |
| 4,000,000 | **2.45**  | ✗          | ✗        |

✗ means the library can't handle that many zones: ZonePlus runs out of memory, and SimpleZone gets slower with every zone it has. QuickZone held 60 FPS in every row.

Measured in Roblox Studio with QuickZone 1.6.0-beta.1, SimpleZone and ZonePlus 3.2.0, median of 3 to 5 runs.

## Installation

### Wally
Add the following to your wally.toml file:

```toml
[dependencies]
QuickZone = "ldgerrits/quickzone@1.6.0-beta.1"
```

### NPM
For roblox-ts projects, install the package as follows:

```Bash
npm i @rbxts/quickzone@1.6.0-beta.1
```

### Creator Store
Get the [QuickZone model](https://create.roblox.com/store/asset/96553484189609/QuickZone) and insert it from the Toolbox into ReplicatedStorage.

### Manual
Download the latest .rbxm model file from the [Releases](https://github.com/LDGerrits/QuickZone/releases) tab and drag it into ReplicatedStorage.

## Quick Start
The following example showcases an anti-gravity system. QuickZone supports three coding styles, so choose the one that fits your architecture.

### Option A: The Lifecycle Approach (Recommended)
Best for clean, modern code. You define relationships in a configuration table (**Declarative**) and use a single function to manage the active state (**Lifecycle**).

```lua
local QuickZone = require(game.ReplicatedStorage.QuickZone)
local Zone, Group, Observer = QuickZone.Zone, QuickZone.Group, QuickZone.Observer

-- Create a group that automatically tracks the client's character (including respawns)
local myPlayer = Group.localPlayer()

-- Find all current and future instances with the 'AntiGravity' tag.
local zones = Zone.fromTag('AntiGravity', {
    metadata = { GravityMultiplier = 0.4 }
})

-- Create an observer subscribed to the group and attached to the zones.
local gravityObserver = Observer.new({ 
    groups = { myPlayer },
    zones = { zones }
})

-- Define behavior
gravityObserver:observe(function(player, zone)
    local character = player.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')
    if not hrp then return end
    
    -- Get the zone's gravity multiplier using metadata.
    local meta = zone:getMetadata()
    local multiplier = meta and meta.GravityMultiplier or 1
    
    -- Create the Anti-Gravity force on enter
    local force = Instance.new('BodyForce')
    force.Name = 'AntiGravityForce'
    force.Force = Vector3.new(0, hrp.AssemblyMass * workspace.Gravity * (1 - multiplier), 0)
    force.Parent = hrp

    -- Automatically destroy the force when the player exits the zone
    return function() 
        force:Destroy()
    end
end)
```

### Option B: The Event-Driven Approach (ZonePlus / SimpleZone Style)
Best for familiarity or for migrating ZonePlus code to QuickZone. You manually 'wire' objects together (**Imperative**) and use standard events like `onEnter` to trigger one-off actions (**Event-Driven**).

```lua
local QuickZone = require(game.ReplicatedStorage.QuickZone)
local Zone, Group, Observer = QuickZone.Zone, QuickZone.Group, QuickZone.Observer
local localPlayer = game:GetService('Players').LocalPlayer

local myPlayer = Group.localPlayer()
local zones = Zone.fromChildren(workspace.AntiGravityParts)
local gravityObserver = Observer.new():subscribe(myPlayer):attach(zones)

-- Connect events
gravityObserver:onLocalPlayerEnter(function(zone)
    local character = localPlayer.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')
    if not hrp then return end

    local ref = zone:getReference() -- This returns the zone's part
    local multiplier = ref and ref:GetAttribute('GravityMultiplier') or 1 -- You can use attributes!

    local force = Instance.new('BodyForce')
    force.Name = 'AntiGravityForce'
    force.Force = Vector3.new(0, hrp.AssemblyMass * workspace.Gravity * (1 - multiplier), 0)
    force.Parent = hrp
end)

gravityObserver:onLocalPlayerExit(function(zone)
    local character = localPlayer.Character
    local hrp = character and character:FindFirstChild('HumanoidRootPart')

    if hrp and hrp:FindFirstChild('AntiGravityForce') then
        hrp.AntiGravityForce:Destroy()
    end
end)
```

### Option C: The Polling Approach (Data-Oriented / ECS)
Use iterators to poll state for continuous logic. To enhance ECS workflows, you can also turn off auto-updating and update QuickZone manually. It is even possible to link a non-player entity to a reference like an Id or an object with `QuickZone:setReference(entity, reference)`, so callbacks and iterators return that reference instead of the entity.

```lua
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')
local QuickZone = require(game.ReplicatedStorage.QuickZone)
local Zone, Group, Observer = QuickZone.Zone, QuickZone.Group, QuickZone.Observer

-- Disable auto-update for deterministic, manual stepping (optional)
QuickZone:setEnabled(false)

local localPlayer = Players.LocalPlayer

-- Add the local player to the spatial group. QuickZone tracks the character's
-- HumanoidRootPart (including respawns) and returns the Player in queries.
local playerGroup = Group.new():add(localPlayer)
local zones = Zone.fromTag('AntiGravity', {
    metadata = { GravityMultiplier = 0.4 }
})
local gravityObserver = Observer.new({ 
    groups = { playerGroup },
    zones = { zones }
})

-- Process all spatial movement and LBVH tree updates in a specific order (only needed if :setEnabled(false))
local function spatialSystem(dt)
    QuickZone:update(dt) 
end

local function gravitySystem(dt)
    -- Instead of creating a BodyForce, we apply continuous math statelessly.
    for player, zone in gravityObserver:iterEntitiesInside() do
        local character = player.Character
        local hrp = character and character:FindFirstChild('HumanoidRootPart')
        if not hrp then continue end

        local meta = zone:getMetadata()
        local multiplier = meta and meta.GravityMultiplier or 1
        
        local upwardForce = hrp.AssemblyMass * workspace.Gravity * (1 - multiplier)
        hrp:ApplyImpulse(Vector3.new(0, upwardForce * dt, 0))
    end
end

RunService.Heartbeat:Connect(function(dt)
    spatialSystem(dt)
    gravitySystem(dt)
end)
```