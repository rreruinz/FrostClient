-- World tab, left panel
return function(ui, page)
	local p = ui.panel(page, 1, "Environment")
	ui.slider(p, "Time of day", 0, 24, 12, function(v)
		game:GetService("Lighting").ClockTime = v
	end)
end
