-- The mods that a player selects or marks as favorite are stored by their UID. Every version of a mod has its own UID, so
-- an update makes a mod disappear from both. We store the names next to the UIDs, to find the new version of a mod. The
-- FAF client treats mods with the same name as versions of the same mod, too.

local Mods = import("/lua/mods.lua")

--- Preferences that hold a set of mod UIDs
local UidSetPreferences = { 'active_mods', 'mods_favorite' }

--- Preference with the names of the mods in these sets, by UID
local NamesPreference = 'mods_names'

--- Maps the name of each installed mod to its UID, to that of the highest version if there are several
---@param installedMods table<string, ModInfo>
---@return table<string, string>
local function MapNamesToUids(installedMods)
    local uids = {}
    for uid, mod in installedMods do
        local name = mod.name
        if type(name) == 'string' then
            local other = installedMods[uids[name]]
            if not other or (tonumber(mod.version) or 0) > (tonumber(other.version) or 0) then
                uids[name] = uid
            end
        end
    end
    return uids
end

--- Replaces mods that are selected or marked as favorite, but no longer installed, with the version of them that is, and
--- remembers the names of all others for the next update.
function UpdateModPreferences()
    local installedMods = Mods.AllMods()
    local uidsByName = MapNamesToUids(installedMods)
    local oldNames = GetPreference(NamesPreference) or {}
    local names = {}

    for _, preference in UidSetPreferences do
        local uids = GetPreference(preference)
        if uids then
            local updatedUids = {}
            local hasChanged = false
            for uid in uids do
                local updatedUid = uid
                if installedMods[uid] then
                    names[uid] = installedMods[uid].name
                else
                    local name = oldNames[uid]
                    updatedUid = name and uidsByName[name]
                    if updatedUid then
                        SPEW(string.format("Mod '%s' in '%s' is updated from %s to %s", name, preference, uid, updatedUid))
                        hasChanged = true
                    else
                        -- not installed at all, it may come back
                        updatedUid = uid
                    end
                    names[updatedUid] = name
                end
                updatedUids[updatedUid] = true
            end

            if hasChanged then
                SetPreference(preference, updatedUids)
            end
        end
    end

    SetPreference(NamesPreference, names)
end
