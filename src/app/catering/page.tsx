"use client";

import { WorkspacePage } from "@/components/WorkspaceGate";
import { BusinessWorkspace } from "@/components/workspace/BusinessWorkspace";

export default function CateringPage() {
  return (
    <WorkspacePage workspace="catering">
      <BusinessWorkspace
        type="catering"
        phase={5}
        planned={["grp.ws.catering.p1", "grp.ws.catering.p2", "grp.ws.catering.p3", "grp.ws.catering.p4", "grp.ws.catering.p5"]}
      />
    </WorkspacePage>
  );
}
