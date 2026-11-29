module("luci.controller.xvcore",package.seeall)
function index()
  if not nixio.fs.access("/etc/config/xvcore") then return end
  entry({"admin","services","xvcore"},cbi("xvcore/settings"),_("xv. Core"),70).dependent=false
end
