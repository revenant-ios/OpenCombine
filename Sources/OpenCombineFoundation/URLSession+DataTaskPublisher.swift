import Foundation

@available(iOS 7.0, *)
extension URLSession {

    public func dataTaskPublisher(for url: URL) -> DataTaskPublisher {
        return DataTaskPublisher(request: URLRequest(url: url), session: self)
    }

    public func dataTaskPublisher(for request: URLRequest) -> DataTaskPublisher {
        return DataTaskPublisher(request: request, session: self)
    }

    public struct DataTaskPublisher: Publisher {

        public typealias Output = (data: Data, response: URLResponse)

        public typealias Failure = URLError

        public let request: URLRequest

        public let session: URLSession

        public init(request: URLRequest, session: URLSession) {
            self.request = request
            self.session = session
        }

        public func receive<S: Subscriber>(subscriber: S)
            where S.Input == Output, S.Failure == Failure
        {
            let subscription = Inner(request: request, session: session, parent: self, downstream: subscriber)
            subscriber.receive(subscription: subscription)
        }
    }
}

@available(iOS 7.0, *)
extension URLSession.DataTaskPublisher {

    fileprivate final class Inner<Downstream: Subscriber>: Subscription, CustomStringConvertible, CustomReflectable,
                                                           CustomPlaygroundDisplayConvertible
        where Downstream.Input == Output, Downstream.Failure == Failure
    {
        var description: String { return "DataTaskPublisher" }

        var playgroundDescription: Any { return "DataTaskPublisher" }

        var customMirror: Mirror {
            lock.lock()
            defer { lock.unlock() }
            return Mirror(self, children: [
                ("task", task as Any),
                ("downstream", downstream as Any),
                ("parent", parent as Any),
                ("demand", demand),
            ])
        }

        private let lock = UnfairLock.allocate()
        private let urlRequest: URLRequest
        private let session: URLSession
        private var parent: URLSession.DataTaskPublisher?
        private var downstream: Downstream?
        private var task: URLSessionDataTask?
        private var demand = Subscribers.Demand.none

        init(request: URLRequest, session: URLSession, parent: URLSession.DataTaskPublisher, downstream: Downstream) {
            self.urlRequest = request
            self.session = session
            self.parent = parent
            self.downstream = downstream
        }

        deinit {
            lock.deallocate()
        }

        func request(_ demand: Subscribers.Demand) {
            lock.lock()
            guard demand > .none, downstream != nil else {
                lock.unlock()
                return
            }
            self.demand += demand
            let task: URLSessionDataTask
            if let started = self.task {
                task = started
            } else {
                task = session.dataTask(with: urlRequest) { [self] data, response, error in
                    deliver(data: data, response: response, error: error)
                }
                self.task = task
            }
            lock.unlock()
            task.resume()
        }

        func cancel() {
            lock.lock()
            let task = self.task
            finish()
            lock.unlock()
            task?.cancel()
        }

        private func finish() {
            downstream = nil
            parent = nil
            task = nil
            demand = .none
        }

        private func deliver(data: Data?, response: URLResponse?, error: Error?) {
            lock.lock()
            guard let downstream = downstream else {
                lock.unlock()
                return
            }
            finish()
            lock.unlock()

            if let error = error {
                let nsError = error as NSError
                let urlError = nsError.domain == NSURLErrorDomain ? URLError(_nsError: nsError) : URLError(.unknown)
                downstream.receive(completion: .failure(urlError))
            } else if let response = response {
                _ = downstream.receive((data: data ?? Data(), response: response))
                downstream.receive(completion: .finished)
            } else {
                downstream.receive(completion: .failure(URLError(.unknown)))
            }
        }
    }
}
