-- joins the two panels of the Misc tab
local left = require(script.Parent:WaitForChild("misc1"))
local right = require(script.Parent:WaitForChild("misc2"))

return function(ui, page)
	left(ui, page)
	right(ui, page)
end
