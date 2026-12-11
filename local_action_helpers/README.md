# Local Action Helpers

Run the repository's Node-based GitHub Actions locally with the Bash runner.
The runner uses the action's `main` entrypoint and executes it from the
repository root, so file inputs can use the same relative paths as they do in
a workflow. Node.js is still required to run Node-based actions.

List supported actions:

```sh
bash local_action_helpers/run.sh list
```

Run an action, passing its inputs with `--input`:

```sh
INPUT_TWILIO_API_KEY=... INPUT_TWILIO_API_SECRET=... \
  bash local_action_helpers/run.sh get-twilio-resource-sid \
  --input TWILIO_AREA=taskrouter \
  --input API_TYPE=Workspaces
```

Inputs are exposed to the action as `INPUT_<NAME>`. Credentials and other
secrets should be provided through environment variables, not command-line
arguments. Action outputs and step summaries are captured and printed after the
action finishes.

This runs the action itself, not a simulator. Actions that call external APIs
can make real changes to the connected accounts. Composite actions are not
supported by this runner.
