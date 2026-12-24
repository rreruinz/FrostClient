-- joins the two panels of the Rage tab
local left = require(script.Parent:WaitForChild("rage1"))
local right = require(script.Parent:WaitForChild("rage2"))

return function(ui, page)
	left(ui, page)
	right(ui, page)
end
