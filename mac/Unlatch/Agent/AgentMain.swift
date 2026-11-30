import Foundation
import os

/// Accepts XPC connections on the agent's MachService, checking each peer's code signature.
final class AgentListener: NSObject, NSXPCListenerDelegate {
    private let agent: EngineAgent
    private let management: Bool

    init(agent: EngineAgent, management: Bool) {
        self.agent = agent
        self.management = management
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Each service has its own interface and an exact signed-client requirement.
        connection.setCodeSigningRequirement(management ? agent.config.managementClientRequirement : agent.config.agentClientRequirement)
        connection.exportedInterface = management ? XPCInterfaces.management() : XPCInterfaces.engine()
        connection.remoteObjectInterface = XPCInterfaces.client()
        let session = ClientSession(agent: agent, connection: connection)
        connection.exportedObject = session
        connection.invalidationHandler = { session.shutdown() }
        connection.resume()
        return true
    }
}

enum AgentMain {
    private static var retained: [AnyObject] = []

    static func run() -> Never {
        let log = Logger(subsystem: "unlatch", category: "agent")
        let config: BundleConfig
        let agent: EngineAgent
        do {
            config = try BundleConfig.from(bundle: .main)
            agent = try EngineAgent(config: config)
        } catch {
            // launchd would restart us in a tight loop (KeepAlive); fail slowly and loudly.
            log.fault("agent cannot start: \(String(describing: error), privacy: .public)")
            sleep(30)
            exit(78) // EX_CONFIG
        }
        let listener = NSXPCListener(machServiceName: config.machServiceName)
        let delegate = AgentListener(agent: agent, management: false)
        let managementListener = NSXPCListener(machServiceName: config.managementMachServiceName)
        let managementDelegate = AgentListener(agent: agent, management: true)
        managementListener.delegate = managementDelegate
        listener.delegate = delegate
        agent.start()
        listener.resume()
        managementListener.resume()
        retained = [agent, listener, delegate, managementListener, managementDelegate]
        log.info("agent listening on \(config.machServiceName, privacy: .public)")
        while true {
            RunLoop.main.run()
        }
    }
}
