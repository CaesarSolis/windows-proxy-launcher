# Windows 桌面代理启动器

一个非官方的 Windows 启动器，用于在已有的代理配置下打开 Microsoft Store 版 Codex。它读取当前用户的 Windows 代理设置，检查登录和服务地址是否可达，再启动应用。它不安装代理客户端、不提供代理节点、不切换系统代理模式，也不添加开机启动项。

## 使用方法

1. 安装 Codex，确保系统有 Windows PowerShell 5.1 和系统自带的 `curl.exe`。此构建使用 x64。
2. 启动代理客户端并设置所需的分流模式。ShadowsocksR 可用 PAC；FlClash 可用规则模式并启用系统代理。两种模式都依赖客户端的规则能正确处理 Codex 登录和服务地址。
3. 如果 Codex 已在运行，先完全退出，再打开启动器。需要只检查网络、不启动 Codex 时，在 PowerShell 运行：

   ```powershell
   .\ChatGPTProxyLauncher.exe --check
   ```

实际使用中，已验证 FlClash 无需开启全局模式也能启动并使用 Codex。其他客户端、分流规则及网络环境可能有不同结果。

诊断会向 OpenAI 登录地址发一个不含凭据的无效请求，预期返回 HTTP 400，并检查 ChatGPT 首页的 HTTPS 响应。检查通过只表示这两个地址有响应，不代表已完成登录，也不验证实时通信或所有附属域名。

## 代理客户端自动启动（可选）

将 `ChatGPTProxyLauncher.local.example.json` 复制到 EXE 同一目录，改名为 `ChatGPTProxyLauncher.local.json`。例如：

```json
{
  "proxyClientExe": "C:\\Apps\\MyProxyClient\\ProxyClient.exe",
  "localHttpProxy": ""
}
```

只填写你信任的代理客户端 EXE。找不到可用路由时，启动器才尝试打开它并重新检查；`--check` 不会打开代理客户端。若客户端不向 Windows 提供代理地址，可以在 `localHttpProxy` 填入自己的回环 HTTP 或 mixed 端口，例如 `http://127.0.0.1:7890`。留空时不启用此兜底。仅 SOCKS 端口不适用。

启动器只把找到的代理地址传给新启动的 Codex 进程，不写入用户级代理环境变量。它不会重现 PAC 对每个域名的完整判定；选中本地代理后，应用实际走哪条线路仍取决于代理客户端，浏览器登录也仍遵循浏览器自己的设置。

## 从源码构建

把 `ChatGPTProxyLauncher.cs` 和 `ChatGPTProxyLauncher.PAC.ps1` 放在同一目录，在该目录下用 PowerShell 运行。以下命令构建不含第三方品牌图标的 EXE：

```powershell
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$source = (Resolve-Path 'ChatGPTProxyLauncher.cs').Path
$payload = (Resolve-Path 'ChatGPTProxyLauncher.PAC.ps1').Path
$target = Join-Path (Get-Location).Path 'ChatGPTProxyLauncher.exe'
& $compiler /nologo /target:exe /platform:x64 "/out:$target" "/resource:$payload,LaunchScript" "$source"
```

## 分享配置与诊断

请分享空白配置示例，不要上传实际的 `*.local.json`、桌面快捷方式、客户端订阅、PAC 文件或未经检查的诊断截图。报告问题时，写明客户端、分流模式和 HTTP 状态码即可。此工具与 OpenAI 及代理客户端的开发者无隶属关系。
