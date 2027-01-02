import Foundation

enum SHPC {
    static let ok = 1
    static let license = -3
    static let okPasswordChange = 3
    static let totpTokenRequest = 170
    static let totpTokenSet = 171
    static let waitForAuthorisation = 190
    static let notifyListChanged = 10001000
    static let notifyCustomerLiveChanged = 10003000
    static let notifyTechPresence = 10004000
    static let notifyMachineAdded = 10007000
    static let notifyMachineOnline = 10008000
    static let notifyMachineOffline = 10009000
    static let notifyMachineRemoved = 10010000
    static let notifyMachineRemovedByID = 10010001
    static let notifyMachineFilterableChanged = 10011000
    static let notifyMachineDataChanged = 10012000
    static let notifySessionAdded = 10013000
    static let notifySessionRemoved = 10014000
    static let notifyUnknown23000 = 10023000
    static let notifySGUpdating = 10024000
    static let notifyRemoteUserAccept = 10025000
    static let notifyBatch = 10026010
    static let notifyTechOnline = 10033011
    static let notifyTechOffline = 10033012
}

enum SHMsg {
    static let mtWrap = -1524849380
    static let getMachineList = 13000
    static let getCustomerList = 12000
    static let getCustomerSessionsList = 14000
    static let connectTo = 2000
    static let connectToMachine = 8000
    static let kill = 5000

    static let socketFirst = -4517462
    static let socketFirstMachinePassword = -572662307
    static let socketBadPassword = 1126292666
    static let socketPasswordOK = -1412623820

    static let key = 65536
    static let mouseMove = 131073
    static let mouseDown = 131074
    static let mouseUp = 131075
    static let mouseWheel = 131076

    static let screenGrab = 196609
    static let screenSizePacket = 196613
    static let screenPacketBatch = 196617
    static let screenContinuous = 196624
    static let screenForceResendAll = 196627
    static let screenPacketAsPNG = 196631

    static let clipGetState = 262162
    static let clipPutState = 262163
    static let clipPutStateAndPaste = 262164
    static let clipState = 262165

    static let asyncCommand = 524288
    static let requestElevationAndRun = 65558
    static let commandGetMachineInfo = -1061158878
    static let commandDoControlAltDelete = -1061158876
    static let commandRunToolboxItem = -1061158811
    static let commandRunToolboxItemStatus = -1061158810
    static let sapiRunTool = 1511063556
    static let muRunTool = 1589727253
    static let error = -286392320
    static let errorElevationRequired = -421134336
    static let commandSessionInfo = -791674879
    static let commandTerminateSession = 202113158
    static let commandReboot = -1061158879
    static let waylandCaptureWarning = 196658

    static let ftpVolumes = 458753
    static let ftpDir = 458755
    static let ftpIntoDir = 458757
    static let ftpFilename = 458758
    static let ftpFileData = 458759
    static let ftpFileEnd = 458760
    static let ftpExitDir = 458768
    static let ftpRequestFile = 458769
    static let ftpError = 458802

    static let terminalCommand = 655362
    static let terminalOutput = 655363
    static let terminalWinSize = 655364
    static let terminalNew = 655369

    static let buttonLeft = 1024
    static let buttonMiddle = 2048
    static let buttonRight = 4096

    static let charUndefined = 65535
    static let vkUndefined = 0
}

enum SHPlane {
    static let techServer = 0
    static let techNotify = 1
    static let userConnect = 2
}

enum SHAuthStatus {
    static let loggedOut = 0
    static let loggedIn = 1
    static let mfaPending = 2
    static let passwordResetRequired = 4
}

enum SHMFAType {
    static let emailRequired = 100
    static let emailResend = 110
    static let appRequired = 120
    static let appResend = 130
    static let appSetupRequired = 140
    static let mfaSwitch = 141
    static let challengeRequired = 150
}

enum SHModifier {
    static let shift = 1
    static let ctrl = 2
    static let meta = 4
    static let alt = 8
}
