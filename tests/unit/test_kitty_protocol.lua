local H = dofile("tests/helpers.lua")
local protocol = require("purrview.kitty.protocol")
local tmux = require("purrview.kitty.tmux")
local eq = H.eq

local T = MiniTest.new_set()

T["placeholder carries row and column diacritics"] = function()
  local cell = protocol.placeholder(0, 1)
  eq(cell, protocol.utf8_char(protocol.PLACEHOLDER) .. protocol.utf8_char(0x0305) .. protocol.utf8_char(0x030D))
  eq(protocol.placeholder(protocol.MAX_INDEX + 1, 0), nil)
  eq(
    protocol.placeholder_run(2, 0, 3),
    protocol.placeholder(2, 0) .. protocol.placeholder(2, 1) .. protocol.placeholder(2, 2)
  )
end

T["id <-> hex"] = function()
  eq(protocol.id_to_hex(0x801001), "#801001")
  eq(protocol.hex_to_id("#801001"), 0x801001)
end

T["base64 fallback matches vim.base64"] = function()
  for _, s in ipairs({ "", "a", "ab", "abc", "\0\255\1purrview" }) do
    eq(protocol._base64_fallback(s), vim.base64.encode(s))
  end
end

T["transmit chunks large direct payloads"] = function()
  local data = string.rep("\1\2\3\4", 4000)
  local chunks = protocol.transmit({ id = 7, width = 40, height = 100, cols = 4, rows = 5, medium = "d", data = data })
  eq(#chunks > 1, true)
  eq(chunks[1]:match("^\27_Ga=T,U=1,f=32,i=7,s=40,v=100,c=4,r=5") ~= nil, true)
  eq(chunks[1]:find("m=1", 1, true) ~= nil, true)
  eq(chunks[#chunks]:find("m=0", 1, true) ~= nil, true)
end

T["parse_response and DA1"] = function()
  eq(protocol.parse_response("\27_Gi=31;OK\27\\"), { id = 31, ok = true, message = "OK" })
  eq(protocol.parse_response("\27_Gi=31;ENOENT:x\27\\").ok, false)
  eq(protocol.is_da1("\27[?62;22c"), true)
  eq(protocol.is_da1("\27[0n"), false)
end

T["tmux wraps commands for DCS passthrough"] = function()
  eq(tmux.wrap("\27_Gx\27\\"), "\27Ptmux;\27\27_Gx\27\27\\\27\\")
end

return T
