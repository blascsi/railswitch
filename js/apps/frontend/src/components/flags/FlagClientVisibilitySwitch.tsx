import { Switch } from "@astryxdesign/core/Switch";
import { useState } from "react";
import { useMutation } from "urql";

import { graphql, readFragment, type FragmentOf } from "../../graphql/graphql";
import { getSubmissionErrors } from "../../utils/apiErrorMessage";

export const flagClientVisibilitySwitch_flag = graphql(`
  fragment flagClientVisibilitySwitch_flag on Flag {
    id
    clientVisible
  }
`);

const UpdateFlagClientVisibilityMutation = graphql(`
  mutation UpdateFlagClientVisibilityMutation(
    $id: ID!
    $input: UpdateFlagInput!
  ) {
    updateFlag(id: $id, input: $input) {
      result {
        id
        clientVisible
      }
      errors {
        message
        fields
      }
    }
  }
`);

type FlagClientVisibilitySwitchProps = {
  flag: FragmentOf<typeof flagClientVisibilitySwitch_flag>;
};

export function FlagClientVisibilitySwitch({
  flag,
}: FlagClientVisibilitySwitchProps) {
  const { id, clientVisible } = readFragment(
    flagClientVisibilitySwitch_flag,
    flag,
  );
  const [{ fetching }, updateFlag] = useMutation(
    UpdateFlagClientVisibilityMutation,
  );
  const [isVisible, setIsVisible] = useState(clientVisible);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  const handleChange = async (checked: boolean) => {
    setErrorMessage(null);

    const { data, error } = await updateFlag({
      id,
      input: { clientVisible: checked },
    });

    if (data?.updateFlag.result != null) {
      setIsVisible(data.updateFlag.result.clientVisible);
      return;
    }

    const failure = getSubmissionErrors(error, data?.updateFlag.errors);
    setErrorMessage(failure.form ?? Object.values(failure.fields).join(" "));
  };

  return (
    <Switch
      label="Visible to client SDKs"
      description="Enabling this immediately exposes the flag for client side evaluation. Use it for flags that don't carry any secrets."
      value={isVisible}
      isLoading={fetching}
      onChange={(checked) => void handleChange(checked)}
      status={
        errorMessage != null
          ? { type: "error", message: errorMessage }
          : undefined
      }
    />
  );
}
