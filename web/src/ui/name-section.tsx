import { useState } from "react"
import { Button, Dialog, FieldError, Form, Heading, Input, Label, Modal, TextField } from "react-aria-components"

/** Asks what a section of the sidebar is to be called. */
export const NameSection = ({ does, name: was, onClose, onName, problemWith, title }: {
  readonly title: string; readonly does: string; readonly name: string
  readonly problemWith: (name: string) => string | undefined
  readonly onName: (name: string) => void; readonly onClose: () => void
}) => {
  const [name, setName] = useState(was), [tried, setTried] = useState(false), problem = tried ? problemWith(name) : undefined
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Form
          validationBehavior="aria"
          onSubmit={(e) => {
            e.preventDefault()
            setTried(true)
            if (problemWith(name) !== undefined) return
            onName(name)
            onClose()
          }}
        >
          <Heading slot="title">{title}</Heading>
          <div className="fields one">
            <TextField value={name} onChange={setName} autoFocus isInvalid={problem !== undefined}>
              <Label>Name</Label><Input className="input" placeholder="Savings" /><FieldError>{problem}</FieldError>
            </TextField>
          </div>
          <div className="buttons">
            <Button className="button" onPress={onClose}>Cancel</Button>
            <Button className="button prominent" type="submit">{does}</Button>
          </div>
        </Form>
      </Dialog>
    </Modal>
  )
}
