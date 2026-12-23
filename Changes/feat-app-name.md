Kind: minor

- `project.appName` names the built app when its product isn't named after `project.name`, such as `Summit Go.app` from `Summit.xcworkspace`. `run.sh` installs and launches that app, `logs.sh` streams its process, and `config.sh appName` prints it. The workspace, the default scheme, the build gate's folder and the simulators keep `project.name`.
- Migration: none.
