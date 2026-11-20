# TLS / PKI Inspector --- PRD + SDD

## 1. 目标

提供开发者常用的证书与 TLS
诊断工具，覆盖证书解析、链验证、域名匹配、有效期、TLS
版本和握手错误。它是诊断工具，不替代 CA、HSM 或生产 PKI 管理平台。

## 2. P0 功能

-   输入域名和端口执行 TLS 握手诊断。
-   导入 PEM/DER 公有证书。
-   展示 Subject、Issuer、SAN、Serial、Validity。
-   展示公钥算法、密钥长度/曲线、签名算法。
-   展示证书链。
-   检查域名匹配和有效期。
-   使用系统信任策略进行 Trust Evaluation。
-   导出脱敏诊断报告。

P1：CSR 解析、OCSP/CRL 查询、mTLS 测试、PEM/DER 转换、证书到期提醒。

## 3. 技术方案

优先评估
Security.framework（证书对象和系统信任评估）、Network.framework（TLS
连接与协商信息）、openssl CLI（可选兼容
Adapter，先探测版本并参数化调用）。

不自建密码算法，不自行实现 X.509 ASN.1 解析器作为首选方案。

## 4. 安全边界

-   默认只访问用户输入的域名/端口。
-   不做网段扫描、端口扫描或未授权探测。
-   不导出私钥。
-   P12/PFX 导入明确说明私钥处理方式，默认不持久化。
-   私钥使用 Keychain 或安全临时机制。
-   日志不记录密码和私钥。
-   区分系统信任、链完整、主机名匹配和有效期。

## 5. 报告字段

Target、Connected IP（可选）、TLS Version、Cipher
Suite（平台允许时）、Leaf Certificate、Certificate Chain、Hostname
Match、Trust Result、Validity、Handshake Error。

## 6. 验收

有效证书通过；过期、域名不匹配、不受信任
CA、链不完整分别给出准确原因；TLS 失败区分
DNS/TCP/握手/Trust；私钥不出现在报告和日志。
