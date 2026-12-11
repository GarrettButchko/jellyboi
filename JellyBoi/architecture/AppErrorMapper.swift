//
//  AppErrorMapper.swift
//  JellyBoi
//

import Foundation
import Get

/// Maps low-level transport, decoding, and HTTP errors into consistent,
/// user-safe error messages without exposing raw NSError internals.
nonisolated enum AppErrorMapper {

    static func userMessage(
        for error: Error,
        fallback: String = "Something went wrong. Please try again."
    ) -> String {
        if error is CancellationError {
            return fallback
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return "You appear to be offline. Check your connection and try again."
            case .timedOut:
                return "The request timed out. Please try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost:
                return "Couldn't reach your Jellyfin server."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
                return "Could not establish a secure connection to your server."
            default:
                return "A network error occurred. Please try again."
            }
        }

        if let apiError = error as? APIError {
            switch apiError {
            case .unacceptableStatusCode(let statusCode):
                switch statusCode {
                case 401:
                    return "Your session expired. Please sign in again."
                case 403:
                    return "You don't have permission to perform this action."
                case 404:
                    return "This item could not be found on the server."
                case 500...599:
                    return "Your Jellyfin server encountered an error. Please try again later."
                default:
                    return "The server returned an unexpected error (HTTP \(statusCode))."
                }
            }
        }

        if error is DecodingError {
            return "Received an unexpected response from the server."
        }

        return fallback
    }
}
