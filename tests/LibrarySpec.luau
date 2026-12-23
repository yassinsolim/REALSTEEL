--!strict

-- Headless checks for the robot models the server loads (RobotLibrary): every mesh of a model is kept wherever it sits in
-- it, and the folder is shared whatever fails to load. Runs without Studio through scripts/run-library-specs.ps1, which
-- passes in the module and its stand-ins for Roblox.

return function(env: any): (number, { string })
	local passed = 0
	local failures: { string } = {}

	local function check(name: string, condition: boolean, detail: any?)
		if condition then
			passed += 1
		else
			table.insert(failures, if detail ~= nil then `{name} ({detail})` else name)
		end
	end

	local function add(className: string, name: string, parent: any): any
		local instance = env.Instance.new(className)
		instance.Name = name
		instance.Parent = parent
		return instance
	end

	-- Loads one robot for each builder, and returns the shared folder, or nil and what went wrong.
	local function preload(builders: { [string]: () -> any }): (any, string?)
		env.reset()
		table.clear(env.robots)
		local id = 0
		for name, build in builders do
			id += 1
			env.robots[name] = { Id = id }
			env.assets[id] = build
		end
		local ok, problem = pcall(env.RobotLibrary.preload)
		return env.ReplicatedStorage:FindFirstChild("Robots"), if ok then nil else tostring(problem)
	end

	local function flat(): any
		local model = env.Instance.new("Model")
		add("Weld", "Weld", add("MeshPart", "Torso", model))
		add("MeshPart", "Head", model)
		return model
	end

	local function nested(): any
		local model = env.Instance.new("Model")
		local torso = add("MeshPart", "Torso", model)
		add("Weld", "Weld", torso)
		add("MeshPart", "Glove", add("MeshPart", "Arm", torso))
		return model
	end

	local function sorted(template: any): string
		local names = {}
		for _, child in template:GetChildren() do
			table.insert(names, child.Name)
		end
		table.sort(names)
		return table.concat(names, " ")
	end

	do
		local robots, problem = preload({ Flat = flat, Nested = nested })
		check("a model with meshes under meshes does not stop the others", robots ~= nil, problem)
		if robots ~= nil then
			check("both robots are shared", robots:GetAttribute("Frames") == 2, robots:GetAttribute("Frames"))
			for name, meshes in { Flat = "Head Torso", Nested = "Arm Glove Torso" } do
				local template = robots:FindFirstChild(name)
				check(`{name} keeps every mesh`, template ~= nil and sorted(template) == meshes)
				if template ~= nil then
					check(`{name} says how many it has`, template:GetAttribute("Parts") == #template:GetChildren())
					check(`{name} holds nothing but meshes`, #template:GetDescendants() == #template:GetChildren())
				end
			end
		end
	end

	do
		local robots, problem = preload({
			Flat = flat,
			Refused = function(): any
				error("asset refused")
			end,
			Empty = function(): any
				return env.Instance.new("Model")
			end,
		})
		check("a model that does not load leaves the others", robots ~= nil and sorted(robots) == "Flat", problem)
		check("and each one left out is said", #env.warnings == 2, #env.warnings)
	end

	return passed, failures
end
