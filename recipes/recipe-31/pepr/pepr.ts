import { PeprModule } from "pepr";
import cfg from "./package.json";
import { DeploymentEvents } from "./capabilities/deployments";

new PeprModule(cfg, [DeploymentEvents]);
