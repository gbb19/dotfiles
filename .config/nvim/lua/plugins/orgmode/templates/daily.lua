return function(context)
  return {
    description = "Daily",
    target = vim.fs.joinpath(context.directory, "journal.org"),
    datetree = {
      tree_type = "day",
    },
    template = [[
* Daily

** What I did
%?

** What I learned / thought

** Problems solved

** Business impact
Expected:
-

Evidence:
-

** Open loops
- [ ]

** Tomorrow
-
]],
  }
end
