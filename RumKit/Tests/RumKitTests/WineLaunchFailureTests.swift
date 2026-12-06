//
//  WineLaunchFailureTests.swift
//  RumKit
//
//  This file is part of Rum.
//
//  Rum is free software: you can redistribute it and/or modify it under the terms
//  of the GNU General Public License as published by the Free Software Foundation,
//  either version 3 of the License, or (at your option) any later version.
//
//  Rum is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with Rum.
//  If not, see https://www.gnu.org/licenses/.
//

import XCTest
@testable import RumKit

final class WineLaunchFailureTests: XCTestCase {
    func testRunProgramArgumentsWaitForStartedProgram() {
        let url = URL(fileURLWithPath: "/Games/Heroes/h3hota HD.exe")

        let arguments = Wine.runProgramArguments(for: url, args: ["-windowed"])

        XCTAssertEqual(arguments, ["start", "/wait", "/unix", "/Games/Heroes/h3hota HD.exe", "-windowed"])
    }

    func testRunProgramDirectoryUsesExecutableParent() {
        let url = URL(fileURLWithPath: "/Games/Heroes/HD_Launcher.exe")

        XCTAssertEqual(Wine.runProgramDirectory(for: url).path, "/Games/Heroes")
    }

    func testDetectsFolderAccessDeniedByMacOSPrivacy() {
        let output = #"""
        wine: could not open working directory L"Z:\\Users\\me\\Downloads\\Game\\", starting in the Windows directory.
        075c:err:module:import_dll Loading library UnityPlayer.dll (needed by L"Z:\\Game.exe") failed (error c0000022).
        075c:err:module:loader_init Importing dlls for L"Z:\\Game.exe" failed, status c0000135
        """#

        XCTAssertEqual(WineLaunchFailure.detect(in: output)?.reason, .folderAccessDenied)
    }

    func testDetectsDLLAccessDeniedWithoutWorkingDirectoryWarning() {
        let output = "0100:err:module:import_dll Loading library Foo.dll failed (error c0000022)."

        XCTAssertEqual(WineLaunchFailure.detect(in: output)?.reason, .folderAccessDenied)
    }

    func testMissingDLLIsNotReportedAsAccessDenied() {
        let output = "0100:err:module:import_dll Loading library Foo.dll failed (error c0000135)."

        XCTAssertNil(WineLaunchFailure.detect(in: output))
    }

    func testDetectsWineVirtualMemoryMappingFailure() {
        let output = """
        002c:err:virtual:try_map_free_area mmap() error Cannot allocate memory
        """

        let failure = WineLaunchFailure.detect(in: output)

        XCTAssertEqual(failure?.reason, .virtualMemoryAllocation)
        XCTAssertEqual(failure?.message, "Wine failed to allocate virtual memory.")
        XCTAssertEqual(
            failure?.recoverySuggestion,
            "Kill the bottle and try again with WineD3D and enhanced sync disabled. "
                + "If it keeps happening, try another Wine version."
        )
    }

    func testDetectsOpenGLVersionFailuresFromDialogsAndConsoles() {
        let messages = [
            #"0024:trace:msgbox:MSGBOX_OnInit L"This game requires OpenGL 3.3 or newer.""#,
            "GLFW Error 65543: WGL: OpenGL profile requested but WGL_ARB_create_context_profile is unavailable",
            "Could not create GL context: The operation completed successfully.",
            "Your video card drivers seem not to support the required OpenGL version.",
            "org.lwjgl.LWJGLException: Pixel format not accelerated",
            "OpenGL core profile 3.2 or later is required"
        ]
        for message in messages {
            let failure = WineLaunchFailure.detect(in: "starting\n\(message)\n")
            XCTAssertEqual(failure?.reason, .openGLVersionUnsupported(canUseWineMetalGL: true), message)
        }
    }

    func testIgnoresOrdinaryOpenGLAndWineDebugLines() {
        let output = """
        Renderer: OpenGL 4.6.0 WineMetalGL Compatibility Profile
        0284:err:d3d:wined3d_check_gl_call >>>>>>> GL_INVALID_FRAMEBUFFER_OPERATION (0x506) from glClear
        0158:err:wgl:create_context OpenGL 3.3 context not supported by this driver
        0158:err:winediag:wined3d_dll_init Setting multithreaded command stream to 0.
        """
        XCTAssertNil(WineLaunchFailure.detect(in: output))
    }

    func testOpenGLDialogIsReportedEvenAfterCleanLongRun() {
        let dialog = WineLaunchFailure.detect(in: #"0024:trace:msgbox:MSGBOX_OnInit L"OpenGL 3.3 is required""#)
        XCTAssertEqual(dialog?.shownInProgramDialog, true)
        XCTAssertEqual(
            WineLaunchFailure.failureToReport(detectedFailure: dialog, terminationStatus: 0, runtime: 60),
            dialog
        )
    }

    func testOpenGLConsoleTextNeedsAFailedOrQuickExit() {
        let console = WineLaunchFailure.detect(in: "OpenGL 4.6 not available, using 4.1\n")
        XCTAssertEqual(console?.shownInProgramDialog, false)
        XCTAssertNil(WineLaunchFailure.failureToReport(detectedFailure: console, terminationStatus: 0, runtime: 60))
        XCTAssertEqual(
            WineLaunchFailure.failureToReport(detectedFailure: console, terminationStatus: 1, runtime: 60),
            console
        )
    }

    func testWineDebugLinesInEveryFormatAreNotProgramOutput() {
        for line in [
            "0024:err:wgl:create_context OpenGL 3.3 not supported",
            "00012a:err:wgl:create_context OpenGL 3.3 not supported",
            "0020:0024:err:wgl:create_context OpenGL 3.3 not supported",
            "1577688.137:0020:0024:warn:wgl:create_context OpenGL 3.3 not supported"
        ] {
            XCTAssertNil(WineLaunchFailure.detect(in: line), line)
        }
    }

    func testLaterWineFailureSupersedesOpenGLHint() {
        let hint = WineLaunchFailure.openGLVersionUnsupported(canUseWineMetalGL: true)
        let mismatch = WineLaunchFailure.detect(in: "wine client error:0: version mismatch 812/806.")
        XCTAssertEqual(hint.superseded(by: mismatch).reason, .wineServerVersionMismatch)
        XCTAssertEqual(mismatch?.superseded(by: hint).reason, .wineServerVersionMismatch)

        var dialog = hint
        dialog.shownInProgramDialog = true
        XCTAssertTrue(hint.superseded(by: dialog).shownInProgramDialog)
    }

    func testOpenGLAdviceNamesTheEngineChangeWhenNeeded() {
        let usable = WineLaunchFailure.openGLVersionUnsupported(canUseWineMetalGL: true)
        let needsEngine = WineLaunchFailure.openGLVersionUnsupported(canUseWineMetalGL: false)
        XCTAssertTrue(usable.recoveryAdvice.contains("Graphics → OpenGL"))
        XCTAssertTrue(needsEngine.recoveryAdvice.contains("Wine 11 engine"))
    }

    func testIgnoresMappingAttemptsAtTopOfAddressSpace() {
        // Sikarugir's Wine 11 logs these on every start, then maps elsewhere and runs normally.
        let output = """
        002c:err:virtual:try_map_free_area mmap() error Cannot allocate memory, range 0x7ffffffb0000-0x7ffffffe9000
        002c:err:virtual:try_map_free_area mmap() error Cannot allocate memory, range 0x7fffff6c0000-0x7fffffff0000
        0134:err:setupapi:SetupDefaultQueueCallbackW copy error 1812
        """

        XCTAssertNil(WineLaunchFailure.detect(in: output))
    }

    func testReportsMappingFailureBelowTopOfAddressSpace() {
        let output = """
        002c:err:virtual:try_map_free_area mmap() error Cannot allocate memory, range 0x7ffffffb0000-0x7ffffffe9000
        002c:err:virtual:try_map_free_area mmap() error Cannot allocate memory, range 0x140000000-0x140024000
        """

        XCTAssertEqual(WineLaunchFailure.detect(in: output)?.reason, .virtualMemoryAllocation)
    }

    func testDetectsWineNestedSignalStackException() {
        let output = """
        00dc:err:virtual:virtual_setup_exception nested exception on signal stack addr 0x7ff806e9d254
        """

        let failure = WineLaunchFailure.detect(in: output)

        XCTAssertEqual(failure?.reason, .virtualMemoryAllocation)
        XCTAssertEqual(failure?.message, "Wine failed while setting up virtual memory.")
    }

    func testDetectsUnsupportedWin32PrefixInWow64Wine() {
        let output = """
        wine: WINEARCH is set to 'win32' but this is not supported in wow64 mode.
        """

        let failure = WineLaunchFailure.detect(in: output)

        XCTAssertEqual(failure?.reason, .unsupportedArchitecture)
        XCTAssertEqual(failure?.message, "This Wine build does not support pure 32-bit bottles.")
        XCTAssertEqual(
            failure?.recoverySuggestion,
            "Create a 64-bit bottle for this Wine build, or install a Wine engine that supports win32 prefixes."
        )
    }

    func testDetectsWineServerVersionMismatch() {
        let output = """
        wine client error:0: version mismatch 932/1809.
        Your wineserver binary was not upgraded correctly,
        or you have an older one somewhere in your PATH.
        Or maybe the wrong wineserver is still running?
        """

        let failure = WineLaunchFailure.detect(in: output)

        XCTAssertEqual(failure?.reason, .wineServerVersionMismatch)
        XCTAssertEqual(failure?.message, "Wine is connected to an incompatible wineserver.")
        XCTAssertEqual(
            failure?.recoverySuggestion,
            "A program from another Wine engine is still running in this bottle. "
                + "Use Stop Bottle in the bottle's toolbar, then try again."
        )
    }

    func testDefersDetectedFailureForLongRunningSuccessfulProcess() {
        let failure = WineLaunchFailure(
            reason: .virtualMemoryAllocation,
            message: "Wine failed to allocate virtual memory.",
            recoveryAdvice: "Try another Wine version.",
            logURL: nil
        )

        let result = WineLaunchFailure.failureToReport(
            detectedFailure: failure,
            terminationStatus: 0,
            runtime: 10
        )

        XCTAssertNil(result)
    }

    func testReportsDetectedFailureForQuickSuccessfulExit() {
        let failure = WineLaunchFailure(
            reason: .virtualMemoryAllocation,
            message: "Wine failed to allocate virtual memory.",
            recoveryAdvice: "Try another Wine version.",
            logURL: nil
        )

        let result = WineLaunchFailure.failureToReport(
            detectedFailure: failure,
            terminationStatus: 0,
            runtime: 1
        )

        XCTAssertEqual(result, failure)
    }

    func testDetectedFailureTakesPrecedenceOverProcessExitStatus() {
        let failure = WineLaunchFailure(
            reason: .unsupportedArchitecture,
            message: "This Wine build does not support pure 32-bit bottles.",
            recoveryAdvice: "Create a 64-bit bottle.",
            logURL: nil
        )

        let result = WineLaunchFailure.failureToReport(
            detectedFailure: failure,
            terminationStatus: 1,
            runtime: 1
        )

        XCTAssertEqual(result, failure)
    }

    func testReportsBareNonZeroExitForQuickFailure() {
        let result = WineLaunchFailure.failureToReport(
            detectedFailure: nil,
            terminationStatus: 1,
            runtime: 1
        )

        XCTAssertEqual(result?.reason, .processExited(1))
    }

    func testDoesNotReportBareNonZeroExitForLongRunningProcess() {
        let result = WineLaunchFailure.failureToReport(
            detectedFailure: nil,
            terminationStatus: 1,
            runtime: 3600
        )

        XCTAssertNil(result)
    }

    func testDoesNotReportZeroExitForQuickProcess() {
        let result = WineLaunchFailure.failureToReport(
            detectedFailure: nil,
            terminationStatus: 0,
            runtime: 1
        )

        XCTAssertNil(result)
    }

    func testReportsDetectedFailureForLongRunningNonZeroExit() {
        let failure = WineLaunchFailure(
            reason: .wineServerVersionMismatch,
            message: "Wine is connected to an incompatible wineserver.",
            recoveryAdvice: "Kill the bottle, then try again.",
            logURL: nil
        )

        let result = WineLaunchFailure.failureToReport(
            detectedFailure: failure,
            terminationStatus: 1,
            runtime: 3600
        )

        XCTAssertEqual(result, failure)
    }
}
