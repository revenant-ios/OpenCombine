//
//  DispatchQueue.swift
//
//
//  Created by Sergej Jaskiewicz on 21.08.2019.
//

import Dispatch

extension DispatchQueue: Combine.Scheduler {

    public struct SchedulerTimeType: Strideable, Codable, Hashable {

        public var dispatchTime: DispatchTime

        public init(_ time: DispatchTime) {
            dispatchTime = time
        }

        public func distance(to other: SchedulerTimeType) -> Stride {
            return Stride(from: dispatchTime, to: other.dispatchTime)
        }

        public func advanced(by stride: Stride) -> SchedulerTimeType {
            return stride.isInfinite
                ? .init(.distantFuture)
                : .init(dispatchTime + stride.wholeSeconds + stride.remainder)
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(dispatchTime.rawValue)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(dispatchTime.uptimeNanoseconds)
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            dispatchTime = try .init(uptimeNanoseconds: container.decode(UInt64.self))
        }

        public struct Stride: SchedulerTimeIntervalConvertible,
                              Comparable,
                              SignedNumeric,
                              ExpressibleByFloatLiteral,
                              Hashable,
                              Codable {

            public typealias FloatLiteralType = Double

            public typealias IntegerLiteralType = Int

            public typealias Magnitude = Int

            private var _nanoseconds: Int64

            public var magnitude: Int {
                get {
                    return Int(clamping: _nanoseconds)
                }
                set {
                    self = .nanoseconds(newValue)
                }
            }

            /// The count of nanoseconds, or, where `Int` cannot hold it, the count of
            /// the finest unit it can hold.
            public var timeInterval: DispatchTimeInterval {
                if let nanoseconds = Int(exactly: _nanoseconds) {
                    return .nanoseconds(nanoseconds)
                }
                if isInfinite {
                    return .never
                }
                if let microseconds = Int(exactly: _nanoseconds / 1_000) {
                    return .microseconds(microseconds)
                }
                if let milliseconds = Int(exactly: _nanoseconds / 1_000_000) {
                    return .milliseconds(milliseconds)
                }
                return .seconds(Int(clamping: _nanoseconds / 1_000_000_000))
            }

            fileprivate var isInfinite: Bool {
                return _nanoseconds == .max
            }

            fileprivate var wholeSeconds: DispatchTimeInterval {
                return .seconds(Int(clamping: _nanoseconds / 1_000_000_000))
            }

            fileprivate var remainder: DispatchTimeInterval {
                return .nanoseconds(Int(_nanoseconds % 1_000_000_000))
            }

            fileprivate init(from start: DispatchTime, to end: DispatchTime) {
                let start = start.uptimeNanoseconds
                let end = end.uptimeNanoseconds
                let distance = Int64(exactly: end >= start ? end - start : start - end)
                _nanoseconds = distance.map { end >= start ? $0 : -$0 } ?? .max
            }

            private init(magnitude: Int64) {
                _nanoseconds = magnitude
            }

            public init(_ timeInterval: DispatchTimeInterval) {
                switch timeInterval {
                case .seconds(let seconds):
                    self = .seconds(seconds)
                case .milliseconds(let milliseconds):
                    self = .milliseconds(milliseconds)
                case .microseconds(let microseconds):
                    self = .microseconds(microseconds)
                case .nanoseconds(let nanoseconds):
                    self = .nanoseconds(nanoseconds)
// This dance is to avoid the warning 'default will never be executed'
// on non-Darwin platforms.
// There really shouldn't be a warning.
// See https://forums.swift.org/t/unknown-default-produces-a-warning-on-linux-with-non-frozen-enum/31687
//
// Thanks to Jeremy David Giesbrecht for suggesting this workaround.
#if canImport(Darwin)
                case .never:
                    self.init(magnitude: .max)
                @unknown default:
                    self.init(__guessFromUnknown: timeInterval)
#else
                default:
                    if case .never = timeInterval {
                        self.init(magnitude: .max)
                    } else {
                        self.init(__guessFromUnknown: timeInterval)
                    }
#endif
                }
            }

            public
            init(__guessFromUnknown timeInterval: DispatchTimeInterval) {

                let referenceTime = DispatchTime(uptimeNanoseconds: .max / 13)
                self = SchedulerTimeType(referenceTime)
                    .distance(to: SchedulerTimeType(referenceTime + timeInterval))
            }

            public init(floatLiteral value: Double) {
                self = .seconds(value)
            }

            public init(integerLiteral value: Int) {
                self = .seconds(value)
            }

            public init?<Source: BinaryInteger>(exactly source: Source) {
                guard let value = Int(exactly: source) else { return nil }
                self = .seconds(value)
            }

            public static func < (lhs: Stride, rhs: Stride) -> Bool {
                return lhs._nanoseconds < rhs._nanoseconds
            }

            public static func * (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(magnitude: 0)
            }

            public static func + (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(magnitude: lhs._nanoseconds + rhs._nanoseconds)
            }

            public static func - (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(magnitude: lhs._nanoseconds - rhs._nanoseconds)
            }

            public static func -= (lhs: inout Stride, rhs: Stride) {
                lhs._nanoseconds -= rhs._nanoseconds
            }

            public static func *= (lhs: inout Stride, rhs: Stride) {
                lhs._nanoseconds = 0
            }

            public static func += (lhs: inout Stride, rhs: Stride) {
                lhs._nanoseconds += rhs._nanoseconds
            }

            public static func seconds(_ value: Double) -> Stride {
                let nanoseconds = value * 1_000_000_000
                if nanoseconds >= Double(Int64.max) {
                    return Stride(magnitude: .max)
                }
                if nanoseconds <= Double(Int64.min) {
                    return Stride(magnitude: .min)
                }
                return Stride(magnitude: Int64(nanoseconds))
            }

            public static func seconds(_ value: Int) -> Stride {
                return Stride(magnitude: clampedIntProduct(Int64(value),
                                                           1_000_000_000))
            }

            public static func milliseconds(_ value: Int) -> Stride {
                return Stride(magnitude: clampedIntProduct(Int64(value), 1_000_000))
            }

            public static func microseconds(_ value: Int) -> Stride {
                return Stride(magnitude: clampedIntProduct(Int64(value), 1_000))
            }

            public static func nanoseconds(_ value: Int) -> Stride {
                return Stride(magnitude: value == .max ? .max : Int64(value))
            }
        }
    }

    /// Options that affect the operation of the dispatch queue scheduler.
    public struct SchedulerOptions {

        public var qos: DispatchQoS

        public var flags: DispatchWorkItemFlags

        public var group: DispatchGroup?

        public init(qos: DispatchQoS = .unspecified,
                    flags: DispatchWorkItemFlags = [],
                    group: DispatchGroup? = nil) {
            self.qos = qos
            self.flags = flags
            self.group = group
        }
    }

    public var minimumTolerance: SchedulerTimeType.Stride {
        return .nanoseconds(0)
    }

    public var now: SchedulerTimeType {
        return .init(.now())
    }

    public func schedule(options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        let options = options ?? SchedulerOptions()
        async(group: options.group,
              qos: options.qos,
              flags: options.flags,
              execute: action)
    }

    public func schedule(after date: SchedulerTimeType,
                         tolerance: SchedulerTimeType.Stride,
                         options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        let options = options ?? SchedulerOptions()
        asyncAfter(deadline: date.dispatchTime,
                   qos: options.qos,
                   flags: options.flags,
                   execute: action)
    }

    public func schedule(after date: SchedulerTimeType,
                         interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride,
                         options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> Cancellable {
        let options = options ?? SchedulerOptions()
        let timer = DispatchSource.makeTimerSource(queue: self)
        timer.setEventHandler(qos: options.qos,
                              flags: options.flags,
                              handler: action)
        timer.schedule(deadline: date.dispatchTime,
                       repeating: interval.timeInterval,
                       leeway: tolerance.timeInterval)
        timer.resume()
        return AnyCancellable(timer.cancel)
    }
}

// This function is taken from swift-corelibs-libdispatch:
// https://github.com/apple/swift-corelibs-libdispatch/blob/c992dacf3ca114806e6ac9ffc9113b19255be9fe/src/swift/Time.swift#L134-L144
//
// Returns m1 * m2, clamped to the range [Int64.min, Int64.max].
// Because of the way this function is used, we can always assume
// that m2 > 0.
private func clampedIntProduct(_ lhs: Int64, _ rhs: Int64) -> Int64 {
    assert(rhs > 0, "multiplier must be positive")
    let (result, overflow) = lhs.multipliedReportingOverflow(by: rhs)
    if overflow {
        return lhs > 0 ? .max : .min
    }
    return result
}
