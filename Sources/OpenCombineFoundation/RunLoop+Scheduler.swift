//
//  RunLoop+Scheduler.swift
//  
//
//  Created by Sergej Jaskiewicz on 13.12.2019.
//

import Foundation

extension RunLoop: Combine.Scheduler {

    /// The scheduler time type used by the run loop.
    public struct SchedulerTimeType: Strideable, Codable, Hashable {

        public var date: Date

        public init(_ date: Date) {
            self.date = date
        }

        public func distance(to other: SchedulerTimeType) -> Stride {
            let absoluteSelf = date.timeIntervalSinceReferenceDate
            let absoluteOther = other.date.timeIntervalSinceReferenceDate
            return Stride(absoluteSelf.distance(to: absoluteOther))
        }

        public func advanced(by value: Stride) -> SchedulerTimeType {
            return SchedulerTimeType(date + value.magnitude)
        }

        public struct Stride: SchedulerTimeIntervalConvertible,
                              Comparable,
                              SignedNumeric,
                              ExpressibleByFloatLiteral,
                              Codable {

            public typealias FloatLiteralType = TimeInterval

            public typealias IntegerLiteralType = TimeInterval

            public typealias Magnitude = TimeInterval

            public var magnitude: TimeInterval

            public var timeInterval: TimeInterval { return magnitude }

            public init(integerLiteral value: TimeInterval) {
                self.magnitude = value
            }

            public init(floatLiteral value: TimeInterval) {
                self.magnitude = value
            }

            public init(_ timeInterval: TimeInterval) {
                self.magnitude = timeInterval
            }

            public init?<Source: BinaryInteger>(exactly source: Source) {
                guard let value = TimeInterval(exactly: source) else { return nil }
                magnitude = value
            }

            public static func < (lhs: Stride, rhs: Stride) -> Bool {
                return lhs.magnitude < rhs.magnitude
            }

            public static func * (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(lhs.magnitude * rhs.magnitude)
            }

            public static func + (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(lhs.magnitude + rhs.magnitude)
            }

            public static func - (lhs: Stride, rhs: Stride) -> Stride {
                return Stride(lhs.magnitude - rhs.magnitude)
            }

            public static func *= (lhs: inout Stride, rhs: Stride) {
                lhs.magnitude *= rhs.magnitude
            }

            public static func += (lhs: inout Stride, rhs: Stride) {
                lhs.magnitude += rhs.magnitude
            }

            public static func -= (lhs: inout Stride, rhs: Stride) {
                lhs.magnitude -= rhs.magnitude
            }

            public static func seconds(_ value: Int) -> Stride {
                return Stride(TimeInterval(value))
            }

            public static func seconds(_ value: Double) -> Stride {
                return Stride(TimeInterval(value))
            }

            public static func milliseconds(_ value: Int) -> Stride {
                return Stride(TimeInterval(value) / 1_000)
            }

            public static func microseconds(_ value: Int) -> Stride {
                return Stride(TimeInterval(value) / 1_000_000)
            }

            public static func nanoseconds(_ value: Int) -> Stride {
                return Stride(TimeInterval(value) / 1_000_000_000)
            }
        }
    }

    public struct SchedulerOptions {
    }

    public func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void) {
        performBlockPortably(action)
    }

    public func schedule(after date: SchedulerTimeType,
                         tolerance: SchedulerTimeType.Stride,
                         options: SchedulerOptions?,
                         _ action: @escaping () -> Void) {
        let timer = Timer(fire: date.date,
                          interval: 0,
                          repeats: false,
                          block: { _ in action() })
        timer.tolerance = tolerance.timeInterval
        add(timer, forMode: .default)
    }

    public func schedule(after date: SchedulerTimeType,
                         interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride,
                         options: SchedulerOptions?,
                         _ action: @escaping () -> Void) -> Cancellable {
        let timer = Timer(fire: date.date,
                          interval: interval.timeInterval,
                          repeats: true,
                          block: { _ in action() })
        timer.tolerance = tolerance.timeInterval
        add(timer, forMode: .default)
        return AnyCancellable { timer.invalidate() }
    }

    public var now: SchedulerTimeType {
        return .init(Date())
    }

    public var minimumTolerance: SchedulerTimeType.Stride {
        return .init(0)
    }
}
