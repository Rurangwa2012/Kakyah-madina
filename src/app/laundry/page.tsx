"use client";

import { WorkspacePage } from "@/components/WorkspaceGate";
import { BusinessWorkspace } from "@/components/workspace/BusinessWorkspace";

export default function LaundryPage() {
  return (
    <WorkspacePage workspace="laundry">
      <BusinessWorkspace
        type="laundry"
        phase={6}
        planned={["grp.ws.laundry.p1", "grp.ws.laundry.p2", "grp.ws.laundry.p3", "grp.ws.laundry.p4", "grp.ws.laundry.p5"]}
      />
    </WorkspacePage>
  );
}
