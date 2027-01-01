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
            let subscription = Inner(request: request, session: session, downstream: subscriber)
            subscriber.receive(subscription: subscription)
        }
    }
}

@available(iOS 7.0, *)
extension URLSession.DataTaskPublisher {

    fileprivate final class Inner<Downstream: Subscriber>: Subscription, CustomStringConvertible
        where Downstream.Input == Output, Downstream.Failure == Failure
    {
        var description: String { return "DataTaskPublisher" }

        private let lock = UnfairLock.allocate()
        private let urlRequest: URLRequest
        private let session: URLSession
        private var downstream: Downstream?
        private var task: URLSessionDataTask?

        init(request: URLRequest, session: URLSession, downstream: Downstream) {
            self.urlRequest = request
            self.session = session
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
            downstream = nil
            let task = self.task
            self.task = nil
            lock.unlock()
            task?.cancel()
        }

        private func deliver(data: Data?, response: URLResponse?, error: Error?) {
            lock.lock()
            guard let downstream = downstream else {
                lock.unlock()
                return
            }
            self.downstream = nil
            self.task = nil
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
