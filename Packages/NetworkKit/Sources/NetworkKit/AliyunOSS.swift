import CryptoKit
import Foundation

/// Direct Aliyun OSS PutObject upload using V1 HMAC-SHA1 signing (same bucket/path as Android's `OSSUtils`).
enum AliyunOSS {
    static let bucket = "htz-storage"
    static let endpoint = "https://htz-storage.oss-cn-shanghai.aliyuncs.com"

    static func uploadAvatar(
        _ jpegData: Data,
        unionid: String,
        fetchKeys: () async throws -> (String, String),
        now: Date = Date()
    ) async throws -> String {
        let (accessKey, secret) = try await fetchKeys()
        let objectKey = "headimages/\(unionid).jpg"
        let request = try putObjectRequest(
            objectKey: objectKey,
            contentType: "image/jpeg",
            date: rfc1123Date(now),
            accessKey: accessKey,
            secret: secret,
            body: jpegData
        )
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NetworkError.apiError("头像上传失败，请稍后重试")
        }
        let timestamp = Int64(now.timeIntervalSince1970 * 1000)
        return "\(endpoint)/\(objectKey)?t=\(timestamp)"
    }

    static func putObjectRequest(
        objectKey: String,
        contentType: String,
        date: String,
        accessKey: String,
        secret: String,
        body: Data
    ) throws -> URLRequest {
        guard let url = URL(string: "\(endpoint)/\(objectKey)") else {
            throw NetworkError.unknown
        }
        let signature = sign(
            method: "PUT",
            contentType: contentType,
            date: date,
            canonicalizedResource: "/\(bucket)/\(objectKey)",
            secret: secret
        )
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.timeoutInterval = 30
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(date, forHTTPHeaderField: "Date")
        request.setValue("OSS \(accessKey):\(signature)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func sign(
        method: String,
        contentType: String,
        date: String,
        canonicalizedResource: String,
        secret: String
    ) -> String {
        let stringToSign = "\(method)\n\n\(contentType)\n\(date)\n\(canonicalizedResource)"
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(stringToSign.utf8), using: key)
        return Data(mac).base64EncodedString()
    }

    static func rfc1123Date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}
