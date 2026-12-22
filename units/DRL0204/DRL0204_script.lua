--****************************************************************************
--**
--**  File     :  /cdimage/units/DRL0204/DRL0204_script.lua
--**  Author(s):  Dru Staltman, Eric Williamson, Gordon Duclos
--**
--**  Summary  :  Cybran Rocket Bot Script
--**
--**  Copyright © 2007 Gas Powered Games, Inc.  All rights reserved.
--****************************************************************************

local CWalkingLandUnit = import("/lua/cybranunits.lua").CWalkingLandUnit

---@class DRL0204 : CWalkingLandUnit
DRL0204 = ClassUnit(CWalkingLandUnit) {
    Weapons = {
        RocketBackpack = ClassWeapon(import("/lua/cybranweapons.lua").CDFRocketIridiumWeapon02) {},
    },

    ---@param self DRL0204
    ---@param rate? number
    TransportAnimationThread = function(self, rate)
        CWalkingLandUnit.TransportAnimationThread(self, rate)

        -- the animation of the drop ends in another pose than the one that the unit stands in, and it would keep the
        -- unit in that pose. A unit that got into a transport again in the meantime has to stay folded
        if rate and rate < 0 and self.TransAnimation and not self:IsUnitState('Attached') then
            self.TransAnimation:Destroy()
            self.TransAnimation = nil
        end
    end,
}
TypeClass = DRL0204