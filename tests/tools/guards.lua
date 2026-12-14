-- Instrumentation hooks: a secret operand in ==, ~= or a truthiness test is an error, like on Forever.
local function chk(v, what) if issecretvalue(v) then error("attempt to " .. what .. " a secret value", 3) end end
function __EQ(a, b) chk(a, "compare"); chk(b, "compare"); return a == b end
function __NE(a, b) chk(a, "compare"); chk(b, "compare"); return a ~= b end
function __T(v) chk(v, "test the truthiness of"); return v end
