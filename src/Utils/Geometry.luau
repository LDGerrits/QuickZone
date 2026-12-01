--!native
--!optimize 2
--!strict

local BLOCK_SHAPE_VALUE = Enum.PartType.Block.Value
local BALL_SHAPE_VALUE = Enum.PartType.Ball.Value
local CYLINDER_SHAPE_VALUE = Enum.PartType.Cylinder.Value
local WEDGE_SHAPE_VALUE = Enum.PartType.Wedge.Value
local CORNER_WEDGE_SHAPE_VALUE = Enum.PartType.CornerWedge.Value
local MESH_SHAPE_VALUE = -1 -- Meshes have no Enum.PartType equivalent
local MESH_TOLERANCE_SQ = 1e-2 * 1e-2 -- 0.01 studs to account for float error up to 50k studs
local HUGE_VECTOR = Vector3.one * math.huge
local NEGATIVE_HUGE_VECTOR = -HUGE_VECTOR

local MORTON_STEPS = { { 16, 0xFF0000FF }, { 8, 0xF00F00F }, { 4, 0x30C30C3 }, { 2, 0x9249249 } }

local expandLUT = table.create(1024) :: { number }
for i = 0, 1023 do
	local value = i
	for _, step in MORTON_STEPS do
		value = bit32.band(bit32.bor(bit32.lshift(value, step[1]), value), step[2])
	end
	expandLUT[i + 1] = value
end

-- Type the vector library with Vector3 for luau-lsp; inlined, so each call stays a fast built-in
local function dot(a: Vector3, b: Vector3): number
	return vector.dot(a :: any, b :: any)
end

local function cross(a: Vector3, b: Vector3): Vector3
	return vector.cross(a :: any, b :: any) :: any
end

local function normalize(v: Vector3): Vector3
	return vector.normalize(v :: any) :: any
end

local function absOf(v: Vector3): Vector3
	return vector.abs(v :: any) :: any
end

local function minOf(a: Vector3, b: Vector3): Vector3
	return vector.min(a :: any, b :: any) :: any
end

local function expandBits(value: number): number
	return expandLUT[bit32.band(value, 0x3FF) + 1]
end

local Geometry = {}

Geometry.BLOCK_SHAPE_VALUE = BLOCK_SHAPE_VALUE
Geometry.BALL_SHAPE_VALUE = BALL_SHAPE_VALUE
Geometry.CYLINDER_SHAPE_VALUE = CYLINDER_SHAPE_VALUE
Geometry.WEDGE_SHAPE_VALUE = WEDGE_SHAPE_VALUE
Geometry.CORNER_WEDGE_SHAPE_VALUE = CORNER_WEDGE_SHAPE_VALUE
Geometry.MESH_SHAPE_VALUE = MESH_SHAPE_VALUE

-- 0 along an axis the half size is perpendicular to, where inf * 0 would be NaN
local function reach(direction: number, half: number): number
	return if direction == 0 then 0 else math.abs(direction) * half
end

function Geometry.getBounds(
	position: Vector3,
	rightAxis: Vector3,
	upAxis: Vector3,
	backAxis: Vector3,
	halfSize: Vector3
): (Vector3, Vector3)
	-- A shape holds the points whose dot with each axis is within its half size: a box spanned by the columns of the
	-- inverse transpose, the cross products below over the determinant. Those are the axes themselves only while they
	-- are orthonormal, unlike a scaled or skewed CFrame.
	local right = cross(upAxis, backAxis)
	local up = cross(backAxis, rightAxis)
	local back = cross(rightAxis, upAxis)
	local det = math.abs(dot(rightAxis, right))
	if det == 0 then
		return NEGATIVE_HUGE_VECTOR, HUGE_VECTOR
	end

	local extent = (absOf(right) * halfSize.X + absOf(up) * halfSize.Y + absOf(back) * halfSize.Z) / det
	-- An infinite size, as for a kill plane, multiplies a zero component into NaN
	if extent ~= extent then
		extent = Vector3.new(
			reach(right.X, halfSize.X) + reach(up.X, halfSize.Y) + reach(back.X, halfSize.Z),
			reach(right.Y, halfSize.X) + reach(up.Y, halfSize.Y) + reach(back.Y, halfSize.Z),
			reach(right.Z, halfSize.X) + reach(up.Z, halfSize.Y) + reach(back.Z, halfSize.Z)
		) / det
	end

	return position - extent, position + extent
end

function Geometry.getMortonScale(sceneMin: Vector3, sceneMax: Vector3): (number, number, number)
	local size = sceneMax - sceneMin
	return 1023 / size.X, 1023 / size.Y, 1023 / size.Z
end

function Geometry.positionToMortonCode(
	position: Vector3,
	sceneMin: Vector3,
	scaleX: number,
	scaleY: number,
	scaleZ: number
): number
	local x = math.floor(math.clamp((position.X - sceneMin.X) * scaleX, 0, 1023))
	local y = math.floor(math.clamp((position.Y - sceneMin.Y) * scaleY, 0, 1023))
	local z = math.floor(math.clamp((position.Z - sceneMin.Z) * scaleZ, 0, 1023))

	return bit32.bor(expandBits(x), bit32.lshift(expandBits(y), 1), bit32.lshift(expandBits(z), 2))
end

local function toObjectSpace(point: Vector3, position: Vector3, right: Vector3, up: Vector3, back: Vector3): Vector3
	local offset = point - position
	return Vector3.new(dot(offset, right), dot(offset, up), dot(offset, back))
end

function Geometry.isPointInShape(
	point: Vector3,
	position: Vector3,
	right: Vector3,
	up: Vector3,
	back: Vector3,
	halfSize: Vector3,
	shapeType: number,
	part: BasePart?
): boolean
	if shapeType == BLOCK_SHAPE_VALUE then
		local localPoint = absOf(toObjectSpace(point, position, right, up, back))
		return minOf(localPoint, halfSize) == localPoint
	elseif shapeType == CYLINDER_SHAPE_VALUE then
		-- Axis along X; no multiply by the length, which is NaN when infinite
		local localPoint = toObjectSpace(point, position, right, up, back)
		local radius = halfSize.Y
		return math.abs(localPoint.X) <= halfSize.X
			and localPoint.Y * localPoint.Y + localPoint.Z * localPoint.Z <= radius * radius
	elseif shapeType == BALL_SHAPE_VALUE then
		local radiusSq = halfSize.X * halfSize.X
		return dot(position - point, position - point) <= radiusSq
	elseif shapeType == WEDGE_SHAPE_VALUE then
		local localPoint = toObjectSpace(point, position, right, up, back)
		local absolutePoint = absOf(localPoint)
		if minOf(absolutePoint, halfSize) == absolutePoint then
			local size = halfSize * 2
			return (localPoint.Y / size.Y - localPoint.Z / size.Z) <= 0
		end
		return false
	elseif shapeType == CORNER_WEDGE_SHAPE_VALUE then
		local size = halfSize * 2
		local localPoint = toObjectSpace(point, position, right, up, back)
		local plane1_normal = normalize(Vector3.new(0, size.Z, size.Y))
		if dot(localPoint, plane1_normal) > 0 then
			return false
		end
		local plane2_normal = normalize(Vector3.new(-size.Y, size.X, 0))
		if dot(localPoint, plane2_normal) > 0 then
			return false
		end
		local absolute_point = absOf(localPoint)
		return minOf(absolute_point, halfSize) == absolute_point
	elseif shapeType == MESH_SHAPE_VALUE then
		if not part then
			return false
		end
		local scale = part.ExtentsSize / (halfSize * 2)
		local partCFrame = part.CFrame
		local query = partCFrame:PointToWorldSpace(toObjectSpace(point, position, right, up, back) * scale)
		local offset = partCFrame:VectorToObjectSpace(part:GetClosestPointOnSurface(query) - query) / scale
		return dot(offset, offset) <= MESH_TOLERANCE_SQ
	end

	return false
end

return Geometry
