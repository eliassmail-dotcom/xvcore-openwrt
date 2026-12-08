"""Exact-source extension of the existing durable transaction library.

Keep version=1 and snapshot/hash fields, add optional r07 phase metadata.
Legacy records remain readable. Do not downgrade while a journal exists.
"""
def patch_module(s):
    def replace(old,new):
        nonlocal s
        if s.count(old)!=1: raise SystemExit("R07 transaction module context mismatch: "+old[:100])
        s=s.replace(old,new,1)
    replace("function M.new(config, marker, pending)",'''local phases = {
  prepared=true, apply=true, applied=true, restart=true, validate=true,
  validated=true, ["rollback-start"]=true, restored=true,
  ["rollback-restart"]=true, ["rollback-verified"]=true,
}
local function identity_ok(s) return type(s)=="string" and s:match("^%d+:%d+$")~=nil end
local function boot_ok(s) return type(s)=="string" and #s==36 and s:match("^[0-9a-f%-]+$")~=nil end
local function metadata_ok(m)
  return type(m)=="table" and phases[m.phase] and boot_ok(m.boot_id)
    and identity_ok(m.core) and type(m.updated)=="number"
end
local function mark(r, phase, boot, core)
  assert(phases[phase] and boot_ok(boot) and identity_ok(core), "invalid R07 phase metadata")
  r.r07={phase=phase,boot_id=boot,core=core,updated=os.time()}
end
function M.new(config, marker, pending)''')
    replace('    return r\n  end\n  local function clean_pending()', '''    assert(r.r07==nil or metadata_ok(r.r07), "invalid R07 phase metadata")
    return r
  end
  local function clean_pending()''')
    replace("  function obj:prepare(before, after)", "  function obj:prepare(before, after, boot, core)")
    replace('    atomic(marker, assert(json.stringify(r)))\n  end\n  function obj:apply()', '''    if boot~=nil or core~=nil then mark(r,"prepared",boot,core) end
    atomic(marker, assert(json.stringify(r)))
  end
  function obj:phase(phase, boot, core)
    local r=load(); clean_pending()
    local current=hash(config)
    local old=r.r07
    if phase=="rollback-start" then
      assert(current==r.before_hash or current==r.after_hash,"external configuration change; refusing phase")
    else
      assert(old and old.boot_id==boot,"R07 phase requires same boot and existing metadata")
      local prev={apply="prepared",restart="applied",validate="restart",
        validated="validate",["rollback-restart"]="restored",["rollback-verified"]="rollback-restart"}
      assert(prev[phase] and old.phase==prev[phase],"invalid R07 phase transition")
      local expected=(phase=="apply" or phase=="rollback-restart" or phase=="rollback-verified") and r.before_hash or r.after_hash
      assert(current==expected,"configuration changed before phase")
      if phase=="validate" or phase=="rollback-verified" then
        assert(core~=old.core,"restart identity unchanged")
      else
        assert(core==old.core,"core identity changed outside restart")
      end
    end
    mark(r,phase,boot,core)
    atomic(marker,assert(json.stringify(r)))
  end
  function obj:apply()''')
    replace('    atomic(config, r.after)\n    assert(hash(config)==r.after_hash, "applied configuration hash mismatch")', '''    if r.r07 then assert(r.r07.phase=="apply","R07 apply not armed") end
    atomic(config, r.after)
    assert(hash(config)==r.after_hash, "applied configuration hash mismatch")
    if r.r07 then
      mark(r,"applied",r.r07.boot_id,r.r07.core)
      atomic(marker,assert(json.stringify(r)))
    end''')
    replace('    if current==r.after_hash and current~=r.before_hash then atomic(config, r.before) end', '''    if r.r07 then assert(r.r07.phase=="rollback-start","R07 rollback not armed") end
    if current==r.after_hash and current~=r.before_hash then atomic(config, r.before) end''')
    replace('    -- Keep the marker until the caller has restarted PassWall successfully.', '''    if r.r07 then
      mark(r,"restored",r.r07.boot_id,r.r07.core)
      atomic(marker,assert(json.stringify(r)))
    end
    -- Keep the marker until the caller has restarted PassWall successfully.''')
    replace('    local expected=outcome=="committed" and r.after_hash or r.before_hash', '''    if r.r07 then
      assert(r.r07.phase==(outcome=="committed" and "validated" or "rollback-verified"),
        "R07 completion not validated")
    end
    local expected=outcome=="committed" and r.after_hash or r.before_hash''')
    return s
def patch_cli(s):
    old='''  local f=assert(io.popen("uci -q changes passwall2", "r"))
  local s=f:read("*a"); f:close(); return s:match("%S")~=nil'''
    new='''  -- Lua 5.1 popen:close does not reliably expose the child exit status.
  -- Emit a sentinel only after successful UCI and rpcd-delta checks.
  local f=assert(io.popen("uci -q changes passwall2 && for p in /tmp/run/rpcd/uci-*/passwall2; do [ ! -s \\"$p\\" ] || exit 1; done && printf '\\\\nR07_UCI_OK\\\\n'", "r"))
  local s=f:read("*a"); f:close(); return s:match("^%s*R07_UCI_OK%s*$")==nil'''
    assert s.count(old)==1
    s=s.replace(old,new,1)
    old='  elseif arg[1]=="prepare" then obj:prepare(assert(arg[2]), assert(arg[3]))'
    assert s.count(old)==1
    return s.replace(old,'''  elseif arg[1]=="prepare" then obj:prepare(assert(arg[2]), assert(arg[3]), assert(arg[4]), assert(arg[5]))
  elseif arg[1]=="phase" then obj:phase(assert(arg[2]), assert(arg[3]), assert(arg[4]))''',1)
