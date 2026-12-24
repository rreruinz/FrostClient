-- joins the two panels of the Visuals tab
local left = require(script.Parent:WaitForChild("visuals1"))
local right = require(script.Parent:WaitForChild("visuals2"))

return function(ui, page)
	left(ui, page)
	right(ui, page)
end
