// Copyright © 2025 Brad Howes. All rights reserved.

import BaseSupport
import CxxStdlib
import DependenciesTestSupport
import Engine
import Foundation
import Testing

@testable import SF2Resources

@Suite
struct SF2ResourcesTests {

  @Test
  func resourcesExist() throws {
    #expect(SF2Resource.resources.count == 4)
    for url in SF2Resource.resources {
      #expect(try url.checkResourceIsReachable() == true)
    }
  }

  @Test
  func resourceByFileName() throws {
    for name in ["RolandNicePiano", "FreeFont", "GeneralUser GS MuseScore v1.442"] {
      let url = try SF2Resource.resource(fileName: name)
      #expect(try url.checkResourceIsReachable())
    }
    #expect(throws: SF2ResourceError.notFound(name: "THIS DOES NOT EXIST")) {
      try SF2Resource.resource(fileName: "THIS DOES NOT EXIST")
    }
  }

  @Test
  func resourceByTag() throws {
    for tag in SF2ResourceTag.allCases {
      let url = SF2Resource.resources[tag.resourceIndex]
      #expect(url == tag.url)
      #expect(try url.checkResourceIsReachable())
    }
  }

  @Test
  func resourceNames() throws {
    #expect(SF2ResourceTag.fluidFont.name == "Fluid R3")
    #expect(SF2ResourceTag.freeFont.name == "FreeFont")
    #expect(SF2ResourceTag.museScore.name == "MuseScore")
    #expect(SF2ResourceTag.rolandNicePiano.name == "Roland Piano")
  }

  @Test
  func fluidFontFileInfo() throws {
    let fileInfo = SF2ResourceTag.fluidFont.fileInfo!
    #expect(String(stdString: fileInfo.embeddedName()) == "Fluid R3 GM")
    #expect(String(stdString: fileInfo.embeddedAuthor()) == "Frank Wen")
    #expect(String(stdString: fileInfo.embeddedComment()) == "")
    #expect(String(stdString: fileInfo.embeddedCopyright()) == "Frank Wen 2000-2002")
    #expect(fileInfo.size() == 189)
  }

  @Test
  func freeFontFileInfo() throws {
    let fileInfo = SF2ResourceTag.freeFont.fileInfo!
    #expect(String(stdString: fileInfo.embeddedName()) == "Free Font GM Ver. 3.2")
    #expect(String(stdString: fileInfo.embeddedAuthor()) == "")
    #expect(String(stdString: fileInfo.embeddedComment()) == "")
    #expect(String(stdString: fileInfo.embeddedCopyright()) == "")

    #expect(fileInfo.size() == 235)
    var presetInfo = try #require(fileInfo[0].value)
    #expect(String(stdString: presetInfo.name()) == "Piano 1")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 0)
    presetInfo = try #require(fileInfo[1].value)
    #expect(String(stdString: presetInfo.name()) == "Piano 2")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 1)
    presetInfo = try #require(fileInfo[2].value)
    #expect(String(stdString: presetInfo.name()) == "Piano 3")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 2)
    presetInfo = try #require(fileInfo[fileInfo.size() - 1].value)
    #expect(String(stdString: presetInfo.name()) == "SFX")
    #expect(presetInfo.bank() == 128)
    #expect(presetInfo.program() == 56)
  }

  @Test
  func rolandNicePianoFileInfo() throws {
    let fileInfo = SF2ResourceTag.rolandNicePiano.fileInfo!
    #expect(String(stdString: fileInfo.embeddedName()) == "User Bank")
    #expect(String(stdString: fileInfo.embeddedAuthor()) == "Vienna Master")
    #expect(String(stdString: fileInfo.embeddedComment()) == "Comments Not Present")
    #expect(String(stdString: fileInfo.embeddedCopyright()) == "Copyright Information Not Present")

    #expect(fileInfo.size() == 1)
    let presetInfo = try #require(fileInfo[0].value)
    #expect(String(stdString: presetInfo.name()) == "Nice Piano")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 1)
  }

  @Test
  func museScoreFileInfo() throws {
    let fileInfo = SF2ResourceTag.museScore.fileInfo!
    #expect(String(stdString: fileInfo.embeddedName()) == "GeneralUser GS MuseScore version 1.442")
    #expect(String(stdString: fileInfo.embeddedAuthor()) == "S. Christian Collins")
    #expect(String(stdString: fileInfo.embeddedComment()) != "")
    #expect(String(stdString: fileInfo.embeddedCopyright()) == "2012 by S. Christian Collins")

    #expect(fileInfo.size() == 270)
    var presetInfo = try #require(fileInfo[0].value)
    #expect(String(stdString: presetInfo.name()) == "Stereo Grand")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 0)
    presetInfo = try #require(fileInfo[1].value)
    #expect(String(stdString: presetInfo.name()) == "Bright Grand")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 1)
    presetInfo = try #require(fileInfo[2].value)
    #expect(String(stdString: presetInfo.name()) == "Electric Grand")
    #expect(presetInfo.bank() == 0)
    #expect(presetInfo.program() == 2)
    presetInfo = try #require(fileInfo[fileInfo.size() - 1].value)
    #expect(String(stdString: presetInfo.name()) == "SFX")
    #expect(presetInfo.bank() == 128)
    #expect(presetInfo.program() == 56)
  }
}
