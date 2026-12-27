import type { ReactNode } from "react"
import { Button, Dialog, Modal } from "react-aria-components"
import { Close } from "./icons.tsx"

/** Where the sidebar is: beside the page, or over it once it's asked for, where there's no room for both. */
export const SidebarPlace = ({ children, isNarrow, isOpen, onOpenChange }: {
  readonly children: ReactNode; readonly isNarrow: boolean; readonly isOpen: boolean; readonly onOpenChange: (isOpen: boolean) => void
}) =>
  isNarrow
    ? (
      <Modal className="sidebar-over" isOpen={isOpen} onOpenChange={onOpenChange} isDismissable>
        <Dialog aria-label="Screens and accounts">
          <Button className="button icon close" aria-label="Close" onPress={() => onOpenChange(false)}><Close /></Button>
          {children}
        </Dialog>
      </Modal>
    )
    : children
