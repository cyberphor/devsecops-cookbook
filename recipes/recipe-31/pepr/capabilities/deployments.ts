import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { createHash } from "node:crypto";
import { Capability, a, Log } from "pepr";

const namespace = "squidfall";
const controller = "http://kagent-controller.kagent.svc.cluster.local:8083";
const execute = promisify(execFile);
const latest = new Map<string, string>();
const started = Date.now();

export const DeploymentEvents = new Capability({
  name: "deployment-events",
  description: "Forward persisted Deployment changes to kagent",
  namespaces: [namespace],
});

async function kagent(args: string[]) {
  const { stdout } = await execute("/usr/local/bin/kagent", [
    "--api-url", controller, "--gateway-url", controller, "-n", "kagent", "agent", ...args,
  ], { timeout: 300000, maxBuffer: 65536 });
  return stdout;
}

const { When, Store } = DeploymentEvents;
When(a.Deployment).IsCreatedOrUpdated().InNamespace(namespace).Watch(async (deployment, phase) => {
  const meta = deployment.metadata;
  if (!meta?.uid || !meta.name || !meta.generation || meta.namespace !== namespace || meta.deletionTimestamp) return;
  const { name, uid, generation } = meta;
  const previous = latest.get(name) || Store.getItem(name);
  const last = previous ? JSON.parse(previous) : undefined;
  if (last?.uid === uid && last.generation >= generation) return;

  // A Kubernetes watch includes status writes and our own scale operation.
  const { replicas, ...spec } = deployment.spec!;
  // The Deployment controller adds this annotation after a CREATE.
  const annotations = { ...meta.annotations };
  delete annotations["deployment.kubernetes.io/revision"];
  const digest = createHash("sha256")
    .update(JSON.stringify([spec, annotations, meta.labels]))
    .digest("hex");
  const checkpoint = JSON.stringify({ uid, generation, replicas, digest });
  const scaleOnly = last?.uid === uid && last.digest === digest && last.replicas !== replicas &&
    meta.managedFields?.some(entry => entry.subresource === "scale" && entry.manager === "kubectl" &&
      Object.hasOwn(entry.fieldsV1?.["f:spec"] ?? {}, "f:replicas"));
  const baseline = !last && phase === "ADDED" && Date.parse(String(meta.creationTimestamp)) < started;
  latest.set(name, checkpoint);
  Store.setItem(name, checkpoint);
  if (scaleOnly || baseline) {
    Log.info({ name, generation, reason: scaleOnly ? "scale" : "baseline" }, "Checkpoint only");
    return;
  }
  const event = { namespace, name, uid, generation, operation: phase, resourceVersion: meta.resourceVersion };
  Log.info(event, "Dispatching Deployment change");
  try {
    const result = JSON.parse(await kagent(["session", "create", "--agent", "squidfall-engineer", "-o", "json"]));
    const session = result.session.id;
    Log.info({ session, name, generation }, "Session created");
    const report = await kagent(["invoke", "--session", session, "--task", JSON.stringify(event)]);
    Log.info({ session, name, generation, report: report.slice(0, 1600) }, "Agent report");
  } catch (error) {
    Log.error({ name, generation, error: String(error).slice(0, 600) }, "Failed to dispatch or complete session");
  }
});

// Pepr 2.0.0 uses namespaces for event matching. Its watch client uses namespace for the API path.
for (const binding of DeploymentEvents.bindings) {
  if (binding.isWatch) Object.assign(binding.filters, { namespace });
}
