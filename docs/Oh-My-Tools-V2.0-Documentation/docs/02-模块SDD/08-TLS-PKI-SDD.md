# TLS / PKI Inspector --- 详细 SDD

## 1. 组件

-   `CertificateImportService`
-   `CertificateParser`
-   `TrustEvaluator`
-   `TLSProbeCoordinator`
-   `TLSConnectionAdapter`
-   `TLSReportBuilder`
-   `PrivateKeyBoundary`

## 2. 诊断流程

``` text
User enters hostname:port
  -> Validate hostname and port
  -> DNS resolution
  -> TCP connect with timeout
  -> TLS handshake
  -> Capture peer certificate chain
  -> Evaluate trust
  -> Check hostname / validity
  -> Build report
```

任何阶段失败都要保留阶段错误，不将所有失败统一显示为"证书错误"。

## 3. 证书模型

CertificateSummary： - fingerprintSHA256 - subject / issuer -
serialNumber - notBefore / notAfter - subjectAlternativeNames -
publicKeyAlgorithm - publicKeySizeOrCurve - signatureAlgorithm -
keyUsage / extendedKeyUsage（可解析时）

不保存私钥字段。

## 4. 信任判断

分别输出： - chainBuildResult - systemTrustResult - hostnameMatch -
validityResult - revocationResult（如实现） - tlsNegotiationResult

系统信任结果必须记录评估时间和系统策略；不能宣称绝对"证书真实"。

## 5. 网络边界

只探测用户显式输入的
Host/Port。禁止网段扫描、端口扫描、自动枚举域名或对第三方目标批量探测。设置连接超时和请求取消。

## 6. 私钥边界

P0 不导入私钥。未来 mTLS/P12 功能必须单独评审，优先使用
Keychain，密码不落日志，临时文件使用安全权限并在结束后清理。

## 7. 验收

覆盖有效、过期、域名不匹配、不受信任 CA、链不完整、DNS 失败、TCP
超时、TLS 协商失败、自签证书、SAN 多域名和证书格式错误。
