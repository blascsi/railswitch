import { Card } from "@astryxdesign/core/Card";
import { pixel, proportional, Table } from "@astryxdesign/core/Table";
import { Text } from "@astryxdesign/core/Text";
import { Token } from "@astryxdesign/core/Token";

import { graphql, readFragment, type FragmentOf } from "../../graphql/graphql";
import { MonospaceToken } from "../MonospaceToken";
import { LinkAnchor } from "../routing/link-components/LinkAnchor";

export const flagsTable_flags = graphql(`
  fragment flagsTable_flags on Flag {
    id
    name
    clientVisible
    project {
      id
      name
    }
  }
`);

type FlagRow = {
  id: string;
  name: string;
  clientVisible: boolean;
  project: { id: string; name: string };
};

type FlagsTableProps = {
  flags: readonly FragmentOf<typeof flagsTable_flags>[];
};

export function FlagsTable({ flags }: FlagsTableProps) {
  const rows = readFragment(flagsTable_flags, flags);

  return (
    <Card>
      <Table<FlagRow>
        data={[...rows]}
        idKey="id"
        columns={[
          {
            key: "name",
            header: "Name",
            width: proportional(1),
            renderCell: (flag) => (
              <LinkAnchor
                from="/o/$organizationId"
                to="/o/$organizationId/project/$projectName/flag/$flagName"
                params={{ projectName: flag.project.name, flagName: flag.name }}
              >
                <Text type="code">{flag.name}</Text>
              </LinkAnchor>
            ),
          },
          {
            key: "project",
            header: "Project",
            width: proportional(1),
            renderCell: (flag) => (
              <LinkAnchor
                from="/o/$organizationId"
                to="/o/$organizationId/project/$projectName"
                params={{ projectName: flag.project.name }}
              >
                <MonospaceToken label={flag.project.name} />
              </LinkAnchor>
            ),
          },
          {
            key: "clientVisible",
            header: "Visibility",
            width: pixel(140),
            renderCell: (flag) =>
              flag.clientVisible ? (
                <Token label="Client & Server" color="green" />
              ) : (
                <Token label="Server only" />
              ),
          },
        ]}
      />
    </Card>
  );
}
