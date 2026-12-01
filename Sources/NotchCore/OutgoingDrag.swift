// SPDX-License-Identifier: MIT

/// Whether something is being dragged out of the notch right now. While it is, the notch doesn't
/// take it for an incoming drop: it would switch tabs under the pointer, or add back what's leaving.
@MainActor
public enum OutgoingDrag {
    public static var isActive = false
}
