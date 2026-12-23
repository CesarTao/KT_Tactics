extends RefCounted
## Only access our named Windows entries, on explicit opt-in. The fixed script
## receives data via a pipe, never via command arguments or a temporary file.
const SCRIPT := """
$ErrorActionPreference='Stop'
try {
  $op=[Console]::ReadLine()
  $service=[Console]::ReadLine()
  $vault=[Windows.Security.Credentials.PasswordVault,Windows.Security.Credentials,ContentType=WindowsRuntime]::new()
  $resource='KT-Tactical/'+$service
  if ($op -eq 'put') {
    $value=[Console]::ReadLine()
    $entry=[Windows.Security.Credentials.PasswordCredential,Windows.Security.Credentials,ContentType=WindowsRuntime]::new($resource,'api',$value)
    $vault.Add($entry)
  } else {
    try { $entry=$vault.Retrieve($resource,'api') }
    catch {
      if ($_.Exception.GetBaseException().HResult -eq -2147023728) { [Console]::WriteLine('missing'); exit }
      throw
    }
    if ($op -eq 'get') {
      $entry.RetrievePassword()
      [Console]::WriteLine('ok:'+$entry.Password)
      exit
    }
    if ($op -eq 'remove') { $vault.Remove($entry) }
  }
  [Console]::WriteLine('ok:')
} catch { [Console]::WriteLine('error') }
"""


static func access(tree: SceneTree, action: String, service: String, endpoint: String, key := "") -> Dictionary:
	if OS.get_name() != "Windows" or service not in ["claude","deepseek"] or action not in ["put","remove","get"]:
		return {}
	if endpoint.length() > 512 or key.length() > 1024:
		return {}
	var exe := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	var process := OS.execute_with_pipe(exe,["-NoLogo","-NoProfile","-NonInteractive","-WindowStyle","Hidden","-EncodedCommand",Marshalls.raw_to_base64(SCRIPT.to_utf16_buffer())])
	if process.is_empty():
		return {}
	var pipe: FileAccess = process.stdio
	pipe.store_line(action)
	pipe.store_line(service)
	if action == "put":
		pipe.store_line(Marshalls.utf8_to_base64(JSON.stringify([endpoint,key])))
	pipe.flush()
	var deadline := Time.get_ticks_msec()+60000
	while OS.is_process_running(process.pid):
		if Time.get_ticks_msec() > deadline:
			pipe.close()
			return {}
		await tree.process_frame
	var reply := pipe.get_line()
	pipe.close()
	if reply == "missing":
		return {"ok":action == "remove"}
	if not reply.begins_with("ok:"):
		return {}
	if action != "get":
		return {"ok":true}
	var pair = JSON.parse_string(Marshalls.base64_to_utf8(reply.substr(3)))
	if pair is Array and pair.size() == 2 and pair[0] == endpoint and pair[1] is String:
		return {"ok":true,"key":pair[1]}
	return {}
