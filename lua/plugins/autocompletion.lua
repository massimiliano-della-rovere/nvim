-- ============================================================
-- plugins/autocompletion.lua -- Neovim 0.12 / blink.cmp 1.x
-- ============================================================
-- LSP, filesystem, buffer e LuaSnip usano sorgenti native.
-- Copilot usa blink-copilot; le sorgenti specialistiche cmp
-- passano per blink.compat 2.x (senza caricare nvim-cmp).
-- Tab/CR/C-y accettano dal menu, senza ghost text.
-- Prima autenticazione: :Copilot auth

local km = require("keymaps")

local function has_non_whitespace_before_cursor()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  return vim.api.nvim_get_current_line():sub(1, col):find("%S") ~= nil
end

local function python_empty_bracket_line()
  if vim.bo.filetype ~= "python" then
    return false
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  if vim.api.nvim_get_current_line():sub(1, col):find("%S") then
    return false
  end

  local parser = vim.treesitter.get_parser(0, "python", { error = false })
  local tree = parser and parser:parse()[1]
  local root = tree and tree:root()
  local function in_string_or_comment(line, column)
    if root then
      local node = root:named_descendant_for_range(line - 1, column - 1, line - 1, column)
      while node do
        if node:type() == "string" or node:type() == "comment" then
          return true
        end
        node = node:parent()
      end
    end
    for _, id in ipairs(vim.fn.synstack(line, column)) do
      local name = vim.fn.synIDattr(id, "name")
      if name:match("[Ss]tring") or name:match("[Cc]omment") then
        return true
      end
    end
    return false
  end

  if in_string_or_comment(row, math.max(1, col)) then
    return false
  end
  local pos = vim.fn.searchpairpos("[[({]", "", "[])}]", "bnW", function()
    return in_string_or_comment(vim.fn.line("."), vim.fn.col("."))
  end, 0, 150)
  return pos[1] > 0
end

local function is_dap_buffer()
  return vim.bo.filetype == "dap-repl" or vim.startswith(vim.bo.filetype, "dapui_")
end

-- Blink non ha complete_common_string: inserisci solo il suffisso
-- comune dei candidati testuali che iniziano con la parola corrente.
local function complete_common_string(cmp)
  local ctx = cmp.get_context()
  if not cmp.is_visible() or not ctx then
    return false
  end
  local typed = ctx.line:sub(ctx.bounds.start_col, ctx.cursor[2])
  local common
  for _, item in ipairs(cmp.get_items()) do
    local word = item.textEdit and item.textEdit.newText or item.insertText or item.label
    if item.insertTextFormat ~= 2 and not word:find("\n", 1, true) and vim.startswith(word, typed) then
      if common == nil then
        common = word
      else
        local length = 0
        for i = 1, math.min(vim.fn.strchars(common), vim.fn.strchars(word)) do
          if vim.fn.strcharpart(common, i - 1, 1) ~= vim.fn.strcharpart(word, i - 1, 1) then
            break
          end
          length = i
        end
        common = vim.fn.strcharpart(common, 0, length)
      end
    end
  end
  if common and #common > #typed then
    return common:sub(#typed + 1)
  end
  return false
end

local function expand_or_jump()
  local luasnip = require("luasnip")
  if luasnip.expand_or_locally_jumpable() then
    luasnip.expand_or_jump()
    return true
  end
  return false
end

return {
  {
    "saghen/blink.cmp",
    version = "1.*",
    dependencies = {
      { "saghen/blink.compat", version = "2.*", opts = {} },
      "fang2hou/blink-copilot",
      "erooke/blink-cmp-latex",
      "mayromr/blink-cmp-dap",
      "zbirenbaum/copilot.lua",
      "folke/lazydev.nvim",
      "kristijanhusak/vim-dadbod-completion",
      "andersevenrud/cmp-tmux",
      { "David-Kunz/cmp-npm", opts = {} },
      "davidsierradz/cmp-conventionalcommits",
      "dmitmel/cmp-cmdline-history",
      "dmitmel/cmp-digraphs",
      "hrsh7th/cmp-calc",
      "hrsh7th/cmp-emoji",
      "hrsh7th/cmp-nvim-lsp-document-symbol",
      "lukas-reineke/cmp-rg",
      { "petertriho/cmp-git", opts = {} },
      "SergioRibera/cmp-dotenv",
      "rafamadriz/friendly-snippets",
      { "L3MON4D3/LuaSnip", version = "v2.*" },
    },
    opts = function()
      local providers = {}
      -- Il nome deve coincidere con quello registrato dalla sorgente cmp.
      for _, name in ipairs({
        "calc",
        "rg",
        "git",
        "tmux",
        "npm",
        "conventionalcommits",
        "cmdline_history",
        "digraphs",
        "emoji",
        "nvim_lsp_document_symbol",
        "dotenv",
      }) do
        providers[name] = { name = name, module = "blink.compat.source", opts = {} }
      end
      providers.rg.min_keyword_length = 3
      providers.copilot = {
        name = "Copilot",
        module = "blink-copilot",
        async = true,
        score_offset = 100,
      }
      providers.lsp = { name = "LSP", score_offset = 90, fallbacks = {} }
      providers.snippets = { name = "Snippet", score_offset = 80 }
      providers.buffer = { name = "Buffer" }
      providers.path = { name = "Filesystem", max_items = 20, fallbacks = {} }
      providers.lazydev = { name = "LazyDev", module = "lazydev.integrations.blink" }
      providers.dadbod = { name = "DB", module = "vim_dadbod_completion.blink" }
      providers.dap = { name = "DAP", module = "blink-cmp-dap" }
      providers.latex_symbols = {
        name = "LaTeX",
        module = "blink-cmp-latex",
        opts = { insert_command = false },
        transform_items = function(_, items)
          for _, item in ipairs(items) do
            local text = item.textEdit.newText
            local codepoint = vim.fn.char2nr(text:sub(2))
            -- La tabella nativa premette "x" agli accenti combinanti
            -- per mostrarli; cmp-latex-symbols inseriva solo l'accento.
            if text:sub(1, 1) == "x" and codepoint >= 0x20D0 and codepoint <= 0x20FF then
              item.textEdit.newText = text:sub(2)
            end
          end
          return items
        end,
        -- La sorgente ha gia' il textEdit completo; il suo resolve
        -- attuale lo sovrascrive con insertText (nil).
        override = {
          resolve = function(_, item, callback)
            callback(item)
          end,
        },
      }
      providers.git.fallbacks = { "buffer" }

      return {
        enabled = function()
          return is_dap_buffer()
            or (vim.bo.buftype ~= "prompt" and (has_non_whitespace_before_cursor() or python_empty_bracket_line()))
        end,
        -- Lua puro: nessun binario Rust dipendente dalla GLIBC del container.
        fuzzy = { implementation = "lua" },
        snippets = { preset = "luasnip" },
        keymap = {
          preset = "none",
          ["<C-Space>"] = { "show" },
          ["<PgUp>"] = { "scroll_documentation_up", "fallback" },
          ["<C-u>"] = { "scroll_documentation_up", "fallback" },
          ["<PgDown>"] = { "scroll_documentation_down", "fallback" },
          ["<C-d>"] = { "scroll_documentation_down", "fallback" },
          ["<CR>"] = { "accept", "fallback" },
          ["<Esc>"] = { "cancel", "fallback" },
          ["<C-e>"] = { "cancel", "fallback" },
          ["<C-y>"] = { "select_and_accept", "fallback" },
          ["<C-n>"] = { "select_next", expand_or_jump, "fallback" },
          ["<C-p>"] = { "select_prev", "snippet_backward", "fallback" },
          ["<Tab>"] = { "select_and_accept", expand_or_jump, "fallback" },
          ["<S-Tab>"] = {
            function(cmp)
              if cmp.is_visible() then
                return cmp.select_prev({ auto_insert = true })
              end
            end,
            "snippet_backward",
            "fallback",
          },
          ["<C-l>"] = { complete_common_string, "fallback" },
        },
        completion = {
          list = { selection = { preselect = true, auto_insert = false } },
          accept = { auto_brackets = { enabled = true } },
          ghost_text = { enabled = false },
          menu = {
            border = "rounded",
            draw = {
              columns = { { "kind_icon", "kind" }, { "label", "label_description", gap = 1 }, { "source_name" } },
            },
          },
          documentation = { auto_show = true, window = { border = "rounded" } },
        },
        -- Signature help nativo: non dipende dal ciclo di vita delle sorgenti cmp.
        signature = { enabled = true, window = { border = "rounded" } },
        sources = {
          default = {
            "copilot",
            "lsp",
            "snippets",
            "buffer",
            "rg",
            "path",
            "calc",
            "dap",
            "latex_symbols",
            "lazydev",
          },
          -- Le altre sorgenti installate restano disponibili ma non vengono
          -- attivate: anche nella vecchia configurazione non erano abilitate.
          per_filetype = {
            gitcommit = { "git", "buffer" },
            ["dap-repl"] = { "dap" },
            dapui_watches = { "dap" },
            dapui_hover = { "dap" },
            sql = { "dadbod" },
            mysql = { "dadbod" },
            plsql = { "dadbod" },
          },
          min_keyword_length = function()
            return (is_dap_buffer() or python_empty_bracket_line()) and 0 or 1
          end,
          providers = providers,
        },
        cmdline = {
          enabled = true,
          keymap = {
            preset = "none",
            ["<C-Space>"] = { "show", "fallback" },
            ["<Tab>"] = { "select_and_accept", "fallback" },
            ["<C-y>"] = { "select_and_accept", "fallback" },
            ["<CR>"] = { "accept", "fallback" },
            ["<C-n>"] = { "select_next", "fallback" },
            ["<C-p>"] = { "select_prev", "fallback" },
            ["<Down>"] = { "select_next", "fallback" },
            ["<Up>"] = { "select_prev", "fallback" },
            ["<C-e>"] = { "cancel", "fallback" },
            ["<C-l>"] = { complete_common_string, "fallback" },
          },
          sources = function()
            if vim.fn.getcmdtype() == ":" then
              return { "path", "cmdline" }
            end
            return { "buffer" }
          end,
          completion = {
            list = { selection = { preselect = true, auto_insert = false } },
            menu = { auto_show = true },
            ghost_text = { enabled = false },
          },
        },
      }
    end,
    config = function(_, opts)
      require("luasnip").config.setup({})
      require("luasnip.loaders.from_vscode").lazy_load()
      local cmp = require("blink.cmp")
      cmp.setup(opts)

      vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP" }, {
        group = vim.api.nvim_create_augroup("PythonBracketCompletion", { clear = true }),
        callback = function(ev)
          if vim.bo[ev.buf].filetype ~= "python" then
            return
          end
          vim.schedule(function()
            if
              vim.api.nvim_get_current_buf() == ev.buf
              and vim.api.nvim_get_mode().mode:sub(1, 1) == "i"
              and python_empty_bracket_line()
            then
              cmp.show()
            end
          end)
        end,
      })

      vim.api.nvim_set_hl(0, "BlinkCmpLabelDeprecated", { bg = "NONE", strikethrough = true, fg = "#808080" })
      vim.api.nvim_set_hl(0, "BlinkCmpLabelMatch", { bg = "NONE", fg = "#569CD6" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindVariable", { bg = "NONE", fg = "#9CDCFE" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindInterface", { link = "BlinkCmpKindVariable" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindText", { link = "BlinkCmpKindVariable" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindFunction", { bg = "NONE", fg = "#C586C0" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindMethod", { link = "BlinkCmpKindFunction" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindKeyword", { bg = "NONE", fg = "#D4D4D4" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindProperty", { link = "BlinkCmpKindKeyword" })
      vim.api.nvim_set_hl(0, "BlinkCmpKindUnit", { link = "BlinkCmpKindKeyword" })
    end,
  },

  -- Copilot: stessi comandi, autenticazione, filetype e NES.
  {
    "zbirenbaum/copilot.lua",
    cmd = "Copilot",
    event = "InsertEnter",
    config = function()
      require("copilot").setup({
        suggestion = { enabled = false },
        panel = { enabled = false },
        server_opts_overrides = {
          settings = {
            advanced = {
              nextEditSuggestions = { enabled = true },
            },
          },
        },
        filetypes = {
          python = true,
          lua = true,
          typescript = true,
          javascript = true,
          TelescopePrompt = false,
          ["dap-repl"] = false,
          gitcommit = false,
          gitrebase = false,
          help = false,
          text = false,
        },
      })
    end,
  },

  -- ============================================================
  -- CopilotC-Nvim/CopilotChat.nvim  --  AI chat in Neovim
  -- ============================================================
  -- Chat con GitHub Copilot direttamente in Neovim, con contesto
  -- del buffer/selezione corrente, diagnostics LSP e storia.
  -- ============================================================
  {
    "CopilotC-Nvim/CopilotChat.nvim",
    branch = "main",
    build = "make tiktoken",
    dependencies = {
      "zbirenbaum/copilot.lua",
      "nvim-lua/plenary.nvim",
    },
    event = "VeryLazy",
    opts = {
      -- https://github.com/CopilotC-Nvim/CopilotChat.nvim/blob/main/lua/CopilotChat/config.lua
      debug = false,
      -- models:
      -- * auto
      -- * claude-haiku-4.5
      -- * gpt-5-mini
      -- * oswe-vscode-prime
      model = "gpt-5-mini",
      temperature = 0.1,
      trusted_tools = nil,
      -- system_prompt = require("CopilotChat.prompts").COPILOT_INSTRUCTIONS,

      headers = {
        user = "👤 You",
        assistant = "🤖 Copilot",
        tool = "🔧 Tool",
      },

      window = {
        layout = "vertical",
        width = 0.40,
        height = 0.50,
        border = "shadow",
        title = " 🤖 Copilot Chat 🤖 ",
        zindex = 50,
      },

      -- mappings = {
      --   complete = { insert = "<Tab>" },
      --   close = { normal = "q", insert = "<C-c>" },
      --   reset = { normal = "<M-r>", insert = "<M-r>" },
      --   submit_prompt = { normal = "<CR>", insert = "<M-CR>" },
      --   accept_diff = { normal = "<M-a>", insert = "<M-a>" },
      --   show_diff = { normal = "<M-d>" },
      --   show_system_prompt = { normal = "<M-s>" },
      --   show_user_selection = { normal = "<M-u>" },
      -- },

      -- Sorgenti di contesto predefinite
      context = "buffer", -- invia il buffer corrente come contesto
      log_path = vim.fn.stdpath("state") .. "/CopilotChat.log",
      history_path = vim.fn.stdpath("data") .. "/copilot_chat_history.json",
      auto_follow_cursor = true,
      auto_fold = true,
      auto_insert_mode = false,
      insert_at_end = false,
      clear_chat_on_new_prompt = false,
      highlight_selection = true,
      separator = "━━",
      show_token_count = true,
    },
    keys = {
      { km.copilot .. "c", ":CopilotChat<CR>", mode = { "n", "v" }, desc = "CopilotChat chat" },
      -- code functions
      { km.copilot .. "d", ":CopilotChatDocs<CR>", mode = "v", desc = "CopilotChat Document code" },
      { km.copilot .. "e", ":CopilotChatExplain<CR>", mode = "v", desc = "CopilotChat Explain code" },
      { km.copilot .. "f", ":CopilotChatFix<CR>", mode = "v", desc = "CopilotChat Fix code" },
      { km.copilot .. "g", ":CopilotChatCommit<CR>", mode = "v", desc = "CopilotChat Commit code" },
      { km.copilot .. "o", ":CopilotChatOptimize<CR>", mode = "v", desc = "CopilotChat Optimize code" },
      { km.copilot .. "r", ":CopilotChatReview<CR>", mode = "v", desc = "CopilotChat Review code" },
      { km.copilot .. "t", ":CopilotChatTests<CR>", mode = "v", desc = "CopilotChat Tests code" },
      -- window functions
      { km.copilot .. "H", ":CopilotChatStop<CR>", mode = "n", desc = "CopilotChat Halt/Stop chat window" },
      { km.copilot .. "L", ":CopilotChatLoad ", mode = "n", desc = "CopilotChat Load chat window" },
      { km.copilot .. "M", ":CopilotChatModel<CR>", mode = "n", desc = "CopilotChat ai Models list" },
      { km.copilot .. "O", ":CopilotChatOpen<CR>", mode = "n", desc = "CopilotChat Open chat window" },
      { km.copilot .. "Q", ":CopilotChatClose<CR>", mode = "n", desc = "CopilotChat Close chat window" },
      { km.copilot .. "R", ":CopilotChatReset<CR>", mode = "n", desc = "CopilotChat Reset chat window" },
      { km.copilot .. "S", ":CopilotChatSave ", mode = "n", desc = "CopilotChat Save chat window" },
      { km.copilot .. "T", ":CopilotChatToggle<CR>", mode = "n", desc = "CopilotChat Toggle chat window" },
    },
    config = function(_, opts)
      local copilot_chat = require("CopilotChat")
      copilot_chat.setup(opts)

      vim.keymap.set({ "n", "v" }, km.copilot .. "a", function()
        copilot_chat.select_prompt()
      end, { desc = "CopilotChat prompt Actions" })

      vim.keymap.set("n", km.copilot .. "q", function()
        vim.ui.input({ prompt = "Copilot Chat: " }, function(input)
          while input == "" do
            input = vim.fn.input("Quick Chat:")
          end
          copilot_chat.ask(input, { selection = "#selection" })
        end)
      end, { desc = "CopilotChat Query" })
    end,
  },
}
