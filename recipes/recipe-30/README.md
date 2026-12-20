# Troubleshoot a Helm chart using the kagent UI

## Ingredients

* [Deploy an agent using kagent and UDS](../recipe-29/README.md)
* [Install kubectl](../setup/README.md#install-kubectl)

## Assumptions

This recipe assumes the following:

* Your current Kubernetes context points to the cluster from Recipe 29
* The `deployment-engineer` agent is ready in the `kagent` namespace
* You know the URL of the kagent UI

## Recipe

A developer expects three replicas of `squidfall-demo`. Helm renders a Deployment with one replica. Use the `deployment-engineer` agent to reproduce the problem and identify the cause.

**Step 1.** Open the kagent UI in your browser.

**Step 2.** Select **Agents**. Select `deployment-engineer` to start a new chat.

**Step 3.** Send the following request. The agent runs Helm, yq and jq in an Agent Substrate sandbox without cluster credentials.

```text
I expected three replicas. Why does Helm render only one?

Run helm create squidfall-demo.
Create faulty.yaml with this single line:

replicaCounts: 3

Run helm template squidfall-demo ./squidfall-demo -f faulty.yaml.
Use yq to select the Deployment and convert it to JSON.
Use jq to print an object with the keys name and replicas.
Compare faulty.yaml with the chart defaults and the Deployment template.
Show the commands, the jq result and the cause.
Do not correct or install the chart.
```

**Step 4.** Compare the jq result with the following output.

```json
{
  "name": "squidfall-demo",
  "replicas": 1
}
```

**Step 5.** Check the agent’s explanation. The Deployment template reads `.Values.replicaCount`. The extra `s` in `replicaCounts` leaves the default value of `1` in effect. The correct entry is `replicaCount: 3`.

To repair a running Deployment automatically, follow [Recipe 31](../recipe-31/README.md).

## Troubleshooting

**The agent does not appear in the kagent UI**

Check the `READY` column. Expect `True`.

```bash
kubectl get agents.api.kagent.dev deployment-engineer -n kagent
```

If the agent is unavailable, follow [Troubleshooting in Recipe 29](../recipe-29/README.md#troubleshooting).

**The agent reports three replicas**

Check the spelling of `replicaCounts` in the agent’s copy of `faulty.yaml`. If the agent corrected the key, start a new chat and repeat step 3 with the original spelling.

## Cleaning Up

**Step 1.** Delete the test chat in the kagent UI. The agent did not install a Helm release.

**Step 2.** If you plan to complete Recipe 31, leave the agent running. Otherwise, follow [Cleaning Up in Recipe 29](../recipe-29/README.md#cleaning-up).
