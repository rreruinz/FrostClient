-- joins the two panels of the Combat tab
local left = require(script.Parent:WaitForChild("combat1"))
local right = require(script.Parent:WaitForChild("combat2"))

return function(ui, page)
	left(ui, page)
	right(ui, page)
end
