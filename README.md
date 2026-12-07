# Lens

The purpose of this program is for me to be able to read a book easily, using a desk-mounted camera.

The book is on a desk.  At any one time, either the left or right page is open and in front of the camera.  The page may be imperfectly opened and therefore not flat -- typically it will be curved. Additionally the page may be rotated about the $z$ axis normal to the desk.

The camera is mounted on an arm:

- pivot at the back of the desk
- hinge in the middle of the arm
- each section of the arm about 35-40cm long
- camera right way at end of arm
- unknown angle of either the pivot at the back of the desk, or the hinge mid-arm, or the camera at the end of the arm
- in any case, "neutral" position of camera is such as to make any image on the desk upside-down with respect to the reader's position
- whole assembly to right of screen and beyond mouse, on right side of desk

Requirement of the lens program:

- in "neutral" mode, turn the natural image round 180˚
- option to invert colours
- option to binarize so page is black or white only, non-page elements are grey
- option to rectify, so that a better rotation angle is applied to the page (say 130-230˚)
- option to dewarp, so the page in view looks flat

The binarize, rectify and dewarp functions must work in real time, with the page most in focus (there will normally only be one).

Need a camera selection facility.

Needs to work on Mac OS (only) in native mode. Can be in C++, Rust or most suitable language.

Program will be developed in steps.

## Building

SwiftPM is not used: the machine has only the Command Line Tools (Swift 5.4),
where SwiftPM, XCTest and the Metal shader compiler are unavailable. Instead:

    ./build.sh          # builds build/Lens.app
    ./build.sh run      # build and launch
    ./build.sh checks   # build and run the unit checks (Sources/LensChecks)

Metal shaders are compiled at runtime from source strings for the same reason.
