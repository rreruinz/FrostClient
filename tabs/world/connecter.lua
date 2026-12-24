-- joins the two panels of the World tab
local left = require(script.Parent:WaitForChild("world1"))
local right = require(script.Parent:WaitForChild("world2"))

return function(ui, page)
	left(ui, page)
	right(ui, page)
end
