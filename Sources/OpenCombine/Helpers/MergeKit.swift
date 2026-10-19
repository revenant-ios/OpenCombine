import COpenCombineHelpers

internal final class MergeInner<Output, Failure: Error, Downstream: Subscriber>: Subscription, Subscriber
    where Downstream.Input == Output, Downstream.Failure == Failure
{
    typealias Input = Output

    private enum State {
        case awaitingSubscriptions
        case active
        case terminated
    }

    private let lock = UnfairLock.allocate()
    private let downstream: Downstream
    private let expectedUpstreamCount: Int

    private var state: State = .awaitingSubscriptions
    private var isDownstreamSubscribed = false
    private var upstreamSubscriptions: [Subscription] = []
    private var receivedUpstreamCount = 0
    private var remainingUpstreamCount: Int
    private var downstreamDemand: Subscribers.Demand = .none

    init(downstream: Downstream, upstreamCount: Int) {
        self.downstream = downstream
        self.expectedUpstreamCount = upstreamCount
        self.remainingUpstreamCount = upstreamCount
    }

    deinit {
        lock.deallocate()
    }

    func request(_ demand: Subscribers.Demand) {
        lock.lock()
        guard case .active = state, demand > .none else {
            lock.unlock()
            return
        }
        downstreamDemand += demand
        let subscriptions = upstreamSubscriptions
        lock.unlock()

        for subscription in subscriptions {
            subscription.request(demand)
        }
    }

    private func deliver(_ value: Output) {
        let additionalDemand = downstream.receive(value)
        guard additionalDemand > .none else { return }
        lock.lock()
        downstreamDemand += additionalDemand
        let subscriptions = upstreamSubscriptions
        lock.unlock()
        for subscription in subscriptions {
            subscription.request(additionalDemand)
        }
    }

    func cancel() {
        lock.lock()
        isDownstreamSubscribed = false
        guard case .terminated = state else {
            state = .terminated
            let subscriptions = upstreamSubscriptions
            upstreamSubscriptions = []
            lock.unlock()
            for subscription in subscriptions {
                subscription.cancel()
            }
            return
        }
        lock.unlock()
    }

    func receive(subscription: Subscription) {
        lock.lock()
        guard case .awaitingSubscriptions = state else {
            lock.unlock()
            subscription.cancel()
            return
        }
        upstreamSubscriptions.append(subscription)
        receivedUpstreamCount += 1
        let isTheLast = receivedUpstreamCount == expectedUpstreamCount
        if isTheLast {
            state = .active
            isDownstreamSubscribed = true
        }
        let isThrough = isTheLast && remainingUpstreamCount == 0
        lock.unlock()
        guard isTheLast else { return }
        downstream.receive(subscription: self)
        if isThrough {
            lock.lock()
            state = .terminated
            lock.unlock()
            downstream.receive(completion: .finished)
        }
    }

    func receive(_ input: Output) -> Subscribers.Demand {
        lock.lock()
        guard case .active = state else {
            lock.unlock()
            return .none
        }
        guard downstreamDemand > .none else {
            lock.unlock()
            return .none
        }
        downstreamDemand -= 1
        lock.unlock()
        deliver(input)
        return .none
    }

    func receive(completion: Subscribers.Completion<Failure>) {
        lock.lock()
        switch completion {
        case .failure(let error):
            guard case .terminated = state else {
                state = .terminated
                let subscriptions = upstreamSubscriptions
                upstreamSubscriptions = []
                lock.unlock()
                for subscription in subscriptions {
                    subscription.cancel()
                }
                downstream.receive(completion: .failure(error))
                return
            }
            lock.unlock()
        case .finished:
            remainingUpstreamCount -= 1
            guard case .active = state, remainingUpstreamCount == 0,
                  isDownstreamSubscribed else {
                lock.unlock()
                return
            }
            state = .terminated
            lock.unlock()
            downstream.receive(completion: .finished)
        }
    }
}

internal protocol CombineLatestChildProtocol: Subscriber {
    var hasValue: Bool { get }
    var upstream: Subscription? { get }
}

internal final class CombineLatestChild<ChildInput, CombinedOutput, CombinedFailure: Error,
                                      Downstream: Subscriber>: CombineLatestChildProtocol
    where Downstream.Input == CombinedOutput, Downstream.Failure == CombinedFailure
{
    typealias Input = ChildInput

    typealias Failure = CombinedFailure

    private let parent: CombineLatestInner<CombinedOutput, CombinedFailure, Downstream>
    private var value: ChildInput?
    private var subscription: Subscription?

    var hasValue: Bool { return value != nil }

    var upstream: Subscription? { return subscription }

    init(parent: CombineLatestInner<CombinedOutput, CombinedFailure, Downstream>) {
        self.parent = parent
    }

    func takeValue() -> ChildInput {
        guard let value = value else { fatalError("CombineLatestChild: no value to take") }
        return value
    }

    func receive(subscription: Subscription) {
        self.subscription = subscription
        parent.childDidSubscribe(subscription)
    }

    func receive(_ input: ChildInput) -> Subscribers.Demand {
        value = input
        parent.childDidReceiveValue(self)
        return .none
    }

    func receive(completion: Subscribers.Completion<Failure>) {
        parent.child(self, didReceive: completion)
    }
}

internal class CombineLatestInner<Output, Failure: Error, Downstream: Subscriber>: Subscription
    where Downstream.Input == Output, Downstream.Failure == Failure
{
    private let lock = UnfairLock.allocate()
    private let downstream: Downstream
    private var children: [any CombineLatestChildProtocol] = []
    private var expectedUpstreamCount: Int
    private var receivedUpstreamCount = 0
    private var remainingUpstreamCount: Int
    private var isDownstreamSubscribed = false
    private var downstreamDemand: Subscribers.Demand = .none
    private var isTerminated = false

    init(downstream: Downstream, upstreamCount: Int) {
        self.downstream = downstream
        self.expectedUpstreamCount = upstreamCount
        self.remainingUpstreamCount = upstreamCount
    }

    internal func connectChild<Upstream: Publisher>(_ upstream: Upstream)
        -> CombineLatestChild<Upstream.Output, Output, Failure, Downstream>
        where Upstream.Failure == Failure
    {
        let child = CombineLatestChild<Upstream.Output, Output, Failure, Downstream>(parent: self)
        children.append(child)
        upstream.subscribe(child)
        return child
    }

    deinit {
        lock.deallocate()
    }

    func combinedValue() -> Output {
        abstractMethod()
    }

    func request(_ demand: Subscribers.Demand) {
        lock.lock()
        guard !isTerminated, demand > .none else {
            lock.unlock()
            return
        }
        downstreamDemand += demand
        let isSendable = isDownstreamSubscribed && hasCombinedValue
        lock.unlock()
        for child in children {
            child.upstream?.request(.max(1))
        }
        if isSendable {
            sendCombinedValueIfPossible()
        }
    }

    func cancel() {
        lock.lock()
        guard !isTerminated else {
            lock.unlock()
            return
        }
        isTerminated = true
        let subscriptions = children.compactMap { $0.upstream }
        lock.unlock()
        for subscription in subscriptions {
            subscription.cancel()
        }
    }

    fileprivate func childDidSubscribe(_ subscription: Subscription) {
        lock.lock()
        guard !isTerminated else {
            lock.unlock()
            subscription.cancel()
            return
        }
        receivedUpstreamCount += 1
        guard receivedUpstreamCount == expectedUpstreamCount else {
            lock.unlock()
            return
        }
        isDownstreamSubscribed = true
        lock.unlock()
        downstream.receive(subscription: self)
    }

    fileprivate func childDidReceiveValue(_ child: any CombineLatestChildProtocol) {
        lock.lock()
        guard !isTerminated, isDownstreamSubscribed, hasCombinedValue, downstreamDemand > .none else {
            lock.unlock()
            return
        }
        lock.unlock()
        sendCombinedValueIfPossible()
    }

    fileprivate func child(_ child: any CombineLatestChildProtocol,
                           didReceive completion: Subscribers.Completion<Failure>) {
        lock.lock()
        switch completion {
        case .failure(let error):
            guard !isTerminated else {
                lock.unlock()
                return
            }
            isTerminated = true
            let subscriptions = children.compactMap { $0.upstream }
            lock.unlock()
            for subscription in subscriptions {
                subscription.cancel()
            }
            downstream.receive(completion: .failure(error))
        case .finished:
            remainingUpstreamCount -= 1
            guard !isTerminated, remainingUpstreamCount > 0 else {
                isTerminated = true
                lock.unlock()
                downstream.receive(completion: .finished)
                return
            }
            lock.unlock()
        }
    }

    private var hasCombinedValue: Bool {
        return children.allSatisfy { $0.hasValue }
    }

    private func sendCombinedValueIfPossible() {
        lock.lock()
        guard !isTerminated, isDownstreamSubscribed,
              downstreamDemand > .none, hasCombinedValue else {
            lock.unlock()
            return
        }
        let value = combinedValue()
        downstreamDemand -= 1
        let isWantedAgain = downstreamDemand > .none
        let children = self.children
        lock.unlock()
        let additionalDemand = downstream.receive(value)
        lock.lock()
        downstreamDemand += additionalDemand
        let isStillWanted = downstreamDemand > .none
        lock.unlock()
        if isWantedAgain || isStillWanted {
            for child in children {
                child.upstream?.request(.max(1))
            }
        }
    }
}
