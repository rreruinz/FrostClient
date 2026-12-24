-- Visuals tab, left panel
return function(ui, page)
	local p = ui.panel(page, 1, "Camera")
	ui.slider(p, "Field of view", 40, 120, 70, function(v)
		local camera = workspace.CurrentCamera
		if camera then camera.FieldOfView = v end
	end)
end
