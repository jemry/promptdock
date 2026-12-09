import Foundation

/// 发送流式请求并逐个产出事件。取消迭代即取消网络请求。
public enum LLMClient {

    /// 判断目标 URL 是否为本机回环地址（Ollama localhost:11434 / LiteLLM 127.0.0.1:4000 等）。
    public static func isLoopback(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              !host.isEmpty else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }

    /// 默认跟随系统代理；但对本机回环地址强制清空代理字典（即使系统开了全局代理也直连免代理）。
    public static func sessionConfiguration(proxy: ProxySetting?, targetURL: URL? = nil) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120    // 两次收到数据之间的最长间隔（本地大模型首字可能较慢）
        config.timeoutIntervalForResource = 600
        if isLoopback(targetURL) {
            config.connectionProxyDictionary = [:]
            return config
        }
        if let proxy {
            config.connectionProxyDictionary = [
                "HTTPEnable": 1, "HTTPProxy": proxy.host, "HTTPPort": proxy.port,
                "HTTPSEnable": 1, "HTTPSProxy": proxy.host, "HTTPSPort": proxy.port,
                "ExceptionsList": ["localhost", "127.0.0.1", "::1", "*.local"],
            ]
        }
        return config
    }

    public static func stream(
        _ request: URLRequest,
        protocol proto: LLMProtocol,
        configuration: @escaping @Sendable () -> URLSessionConfiguration
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let cfg = configuration()
                if isLoopback(request.url) { cfg.connectionProxyDictionary = [:] }
                let session = URLSession(configuration: cfg)
                defer { session.finishTasksAndInvalidate() }
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count > 64_000 { break }
                        }
                        throw LLMError(LLMRequestBuilder.errorMessage(status: status, body: body))
                    }

                    let parser: any StreamLineParser = proto == .anthropic ? AnthropicStreamParser() : OpenAIStreamParser()
                    for try await line in bytes.lines {
                        for event in parser.events(forLine: line) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish()
                } catch let error as URLError {
                    continuation.finish(throwing: LLMError(
                        "网络错误：\(error.localizedDescription)（请检查 base_url 与代理）"))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
