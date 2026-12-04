import { FormLayout } from "@astryxdesign/core/FormLayout";
import { Stack } from "@astryxdesign/core/Stack";
import z from "zod";

import { useAppForm } from "../../forms/formHook";
import type { FragmentOf } from "../../graphql/graphql";
import { lowercaseLettersAndUnderscoresSchema } from "../../schemas/lowercaseLettersAndUnderscoresSchema";
import {
  noSubmissionErrors,
  unexpectedSubmissionError,
  type SubmissionErrors,
} from "../../utils/apiErrorMessage";
import {
  projectOptions,
  type projectSelector_projects,
} from "../projects/projectOptions";

const flagSchema = z.object({
  name: lowercaseLettersAndUnderscoresSchema,
  project_id: z.uuid("Select a parent project"),
  client_visible: z.boolean(),
});

type FlagFormInput = z.input<typeof flagSchema>;

export type FlagFormValues = z.output<typeof flagSchema>;

type FlagFormProps = {
  projects: readonly FragmentOf<typeof projectSelector_projects>[];
  submitLabel: string;
  isPending: boolean;
  initialValues?: FlagFormInput;
  onSubmit: (values: FlagFormValues) => Promise<SubmissionErrors | undefined>;
};

export function FlagForm({
  projects,
  submitLabel,
  isPending,
  initialValues = { name: "", project_id: "", client_visible: false },
  onSubmit,
}: FlagFormProps) {
  const form = useAppForm({
    defaultValues: initialValues,
    validators: { onSubmit: flagSchema },
    onSubmit: async ({ value, formApi }) => {
      formApi.setErrorMap({ onSubmit: noSubmissionErrors });

      try {
        const failure = await onSubmit(flagSchema.parse(value));

        if (failure != null) {
          formApi.setErrorMap({ onSubmit: failure });
        }
      } catch {
        formApi.setErrorMap({ onSubmit: unexpectedSubmissionError });
      }
    },
  });

  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        void form.handleSubmit();
      }}
    >
      <Stack gap={4}>
        <FormLayout defaultOptionality="required">
          <form.AppField name="name">
            {(field) => <field.TextInput label="Name" placeholder="my_flag" />}
          </form.AppField>
          <form.AppField name="project_id">
            {(field) => (
              <field.Selector
                label="Parent project"
                placeholder="Choose a project"
                options={projectOptions(projects)}
              />
            )}
          </form.AppField>
          <form.AppField name="client_visible">
            {(field) => (
              <field.Switch
                label="Visible to client SDKs"
                description="Enabling this also exposes the flag for client side evaluation. Use it for flags that don't carry any secrets."
              />
            )}
          </form.AppField>
        </FormLayout>
        <form.AppForm>
          <Stack
            direction="horizontal"
            hAlign="end"
            vAlign="center"
            gap={3}
            wrap="wrap"
          >
            <form.FormError />
            <form.SubmitButton
              label={submitLabel}
              isPending={isPending}
              requiresChanges
            />
          </Stack>
        </form.AppForm>
      </Stack>
    </form>
  );
}
