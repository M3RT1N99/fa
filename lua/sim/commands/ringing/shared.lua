--******************************************************************************************************
--** Copyright (c) 2022  Willem 'Jip' Wijnia
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************

local FindNearestUnit = import("/lua/sim/commands/shared.lua").FindNearestUnit
local SortOffsetsByDistanceToPoint = import("/lua/sim/commands/shared.lua").SortOffsetsByDistanceToPoint

-- upvalue scope for performance
local IsEnemy = IsEnemy
local IssueGuard = IssueGuard
local IssueRepair = IssueRepair
local IssueCapture = IssueCapture
local IssueReclaim = IssueReclaim
local GetTerrainHeight = GetTerrainHeight
local EntityCategoryContains = EntityCategoryContains
local EntityCategoryFilterDown = EntityCategoryFilterDown
local IssueBuildAllMobile = IssueBuildAllMobile

-- cached for performance
local CacheX1 = {}
local CacheZ1 = {}
local CacheX2 = {}
local CacheZ2 = {}

local BuildLocation = {}
local EmptyTable = {}

-- Scan and gather build skirts in the surrounding area. This is used as an alternative 
-- to relying on `brain:CanBuildStructureAt(...)` as it returns false positives.
---@param cx number
---@param cz number
---@param skirtSize number
---@param cx1 number[]  # re-useable array
---@param cz1 number[]  # re-useable array
---@param cx2 number[]  # re-useable array
---@param cz2 number[]  # re-useable array
---@return number[]
---@return number[]
---@return number[]
---@return number[]
---@return number
---@return Unit[]       # the unit of each skirt
function FindBuildingSkirts(cx, cz, skirtSize, cx1, cz1, cx2, cz2)

    local x1 = cx - (skirtSize + 10)
    local z1 = cz - (skirtSize + 10)
    local x2 = cx + (skirtSize + 10)
    local z2 = cz + (skirtSize + 10)

    -- clear out the cache
    for k = 1, table.getn(cx1) do
        cx1[k] = nil
        cz1[k] = nil
        cx2[k] = nil
        cz2[k] = nil
    end

    -- find all units that may prevent us from building
    local structures = GetUnitsInRect(x1, z1, x2, z2)
    if not structures then
        return cx1, cz1, cx2, cz2, 0, {}
    end

    structures = EntityCategoryFilterDown(categories.STRUCTURE + categories.EXPERIMENTAL, structures)

    -- populate the skirts to check
    local buildingSkirtCount = 0
    for k, unit in structures do
        local blueprint = unit:GetBlueprint()
        local px, _, pz = unit:GetPositionXYZ()
        local sx, sz = 0.5 * blueprint.Physics.SkirtSizeX, 0.5 * blueprint.Physics.SkirtSizeZ
        cx1[k] = px - sx
        cz1[k] = pz - sz
        cx2[k] = px + sz
        cz2[k] = pz + sz
        buildingSkirtCount = buildingSkirtCount + 1
    end

    return cx1, cz1, cx2, cz2, buildingSkirtCount, structures
end

--- Returns whether the unit is what the ring has at the given location, of any faction
---@param unit Unit
---@param blueprintId UnitId
---@param bx number
---@param bz number
---@return boolean
local function IsBuildingOfRing(unit, blueprintId, bx, bz)
    -- only the first letters of the identifier differ between the factions
    if unit.UnitId:sub(3) ~= blueprintId:sub(3) then
        return false
    end

    local ux, _, uz = unit:GetPositionXYZ()
    return math.abs(ux - bx) < 0.5 and math.abs(uz - bz) < 0.5
end

--- Returns whether the army knows of the structure, for structures it is sufficient to have seen it once
---@param structure Unit
---@param army Army
---@return boolean
local function IsKnownStructure(structure, army)
    local blip = structure:GetBlip(army)
    return (blip and blip:IsSeenEver(army)) or false
end

--- Finishes the buildings that we started before, captures those of enemies, reclaims other structures of enemies that are in the way, and then builds the rest of the ring
---@param target Unit
---@param engineers Unit[]
---@param offsets { [1]: number, [2]: number }[]
---@param blueprintId UnitId
function RingUnit(target, engineers, offsets, blueprintId)
    local faction = engineers[1].Blueprint.FactionCategory
    local engineersOfFaction = EntityCategoryFilterDown(categories[faction], engineers)
    local engineersOther = EntityCategoryFilterDown(categories.ALLUNITS - categories[faction], engineers)

    ---------------------------------------------------------------------------
    -- determine all units in surroundings that may block construction

    local blueprint = target:GetBlueprint()
    local skirtSize = blueprint.Physics.SkirtSizeX
    local cx, _, cz = target:GetPositionXYZ()
    local cx1, cz1, cx2, cz2, buildingSkirtCount, structures = FindBuildingSkirts(cx, cz, skirtSize, CacheX1, CacheZ1, CacheX2,
        CacheZ2)

    ---------------------------------------------------------------------------
    -- filter engineers and sort offsets

    local nearestEngineer = FindNearestUnit(engineersOfFaction, cx, cz)
    if nearestEngineer then
        local ex, _, ez = nearestEngineer:GetPositionXYZ()
        SortOffsetsByDistanceToPoint(offsets, cx, cz, ex, ez)
    end

    ---------------------------------------------------------------------------
    -- finish what we started before

    local army = engineers[1].Army
    for _, offset in offsets do
        for k = 1, buildingSkirtCount do
            local structure = structures[k]
            if structure.Army == army and structure:GetFractionComplete() < 1 and
                IsBuildingOfRing(structure, blueprintId, cx + offset[1], cz + offset[2])
            then
                IssueRepair(engineersOfFaction, structure)
            end
        end
    end

    ---------------------------------------------------------------------------
    -- issue the build orders

    local brain = engineers[1]:GetAIBrain()
    local physics = __blueprints[blueprintId].Physics
    local sx, sz = 0.5 * physics.SkirtSizeX, 0.5 * physics.SkirtSizeZ
    local canCapture = engineers[1]:TestCommandCaps('RULEUCC_Capture')

    local buildLocation = BuildLocation
    local emptyTable = EmptyTable
    for _, offset in offsets do
        local bx = cx + offset[1]
        local bz = cz + offset[2]

        buildLocation[1] = bx
        buildLocation[3] = bz
        buildLocation[2] = GetTerrainHeight(bx, bz)

        -- determine what is in the way
        local isCovered = false
        local isObstructed = false
        local hasEnemyStructure = false
        local structureToCapture
        local structuresToReclaim = {}
        for k = 1, buildingSkirtCount do
            local overlaps = bx + sx > cx1[k] and bx - sx < cx2[k] and bz + sz > cz1[k] and bz - sz < cz2[k]
            if overlaps then
                local structure = structures[k]
                if IsEnemy(army, structure.Army) and EntityCategoryContains(categories.STRUCTURE, structure) then
                    hasEnemyStructure = true

                    -- we act as if we can build when we do not know of the structure, as the order would give it away otherwise
                    if IsKnownStructure(structure, army) then
                        -- a structure that is still being built can't be captured
                        if canCapture and structure:GetFractionComplete() >= 1 and structure:IsCapturable() and
                            IsBuildingOfRing(structure, blueprintId, bx, bz)
                        then
                            structureToCapture = structure
                        else
                            table.insert(structuresToReclaim, structure)
                        end
                    end
                else
                    isObstructed = true
                    if bx > cx1[k] and bx < cx2[k] and bz > cz1[k] and bz < cz2[k] then
                        isCovered = true
                    end
                end
            end
        end

        -- determine if location is free to build, the brain does not know that we remove the structures of enemies
        local freeToBuild
        if hasEnemyStructure then
            freeToBuild = not isObstructed
        else
            freeToBuild = not isCovered and brain:CanBuildStructureAt(blueprintId, buildLocation)
        end

        if structureToCapture then
            IssueCapture(engineersOfFaction, structureToCapture)
        elseif freeToBuild then
            for _, structure in structuresToReclaim do
                IssueReclaim(engineersOfFaction, structure)
            end
            IssueBuildAllMobile(engineersOfFaction, buildLocation, blueprintId, emptyTable)
        end
    end

    ---------------------------------------------------------------------------
    -- issue assist orders for remaining engineers

    IssueGuard(engineersOther, engineersOfFaction[1])
end
