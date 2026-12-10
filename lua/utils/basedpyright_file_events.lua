local M = {}

-- Su Linux Neovim non abilita i watcher LSP per default; BasedPyright
-- deve ricevere un evento di creazione per aggiornare gli import.
local function notify_created(path)
  if type(path) ~= "string" or path == "" then
    return
  end

  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  for _, client in ipairs(vim.lsp.get_clients({ name = "basedpyright" })) do
    local folders = client.workspace_folders or {}
    for _, folder in ipairs(folders) do
      local root = vim.fs.normalize(vim.uri_to_fname(folder.uri))
      if vim.fs.relpath(root, path) then
        client:notify("workspace/didChangeWatchedFiles", {
          changes = { { uri = vim.uri_from_fname(path), type = vim.lsp.protocol.FileChangeType.Created } },
        })
        break
      end
    end
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("BasedPyrightFileEvents", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function(ev)
      vim.b[ev.buf].basedpyright_new_file = vim.bo[ev.buf].buftype == "" and vim.uv.fs_stat(ev.match) == nil
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(ev)
      if vim.b[ev.buf].basedpyright_new_file then
        vim.b[ev.buf].basedpyright_new_file = nil
        notify_created(ev.match)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "OilActionsPost",
    callback = function(ev)
      if ev.data.err then
        return
      end
      for _, action in ipairs(ev.data.actions) do
        if action.type == "create" and vim.startswith(action.url, "oil://") then
          notify_created(action.url:sub(#"oil://" + 1))
        end
      end
    end,
  })

  local events = require("neo-tree.events")
  local handler = { id = "basedpyright-file-created", event = events.FILE_ADDED, handler = notify_created }
  events.unsubscribe(handler)
  events.subscribe(handler)
end

return M
