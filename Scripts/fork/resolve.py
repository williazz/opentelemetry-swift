"""Resolves the known conflicts between stack items. usage: resolve.py <timeline|views|hangs|replay|jitter|taps|applaunch|coreml|defaultview|dyld|mainthread|activity>

Prints the paragraph squash.sh adds to the commit message."""
import re,subprocess,sys
def sub(p, pat, fn):
    s=open(p).read()
    s=re.sub(pat, fn, s, flags=re.S)
    assert '<<<<<<<' not in s and '>>>>>>>' not in s, p
    open(p,'w').write(s)
D='Examples/HackerNewsDemo/'
which=sys.argv[1]
if which in ('timeline', 'views'):
    # timeline: #1340 squashed onto a stack with #1321. views: #1321 squashed onto an
    # upstream main that already has #1340. The conflicts are the same, sides swapped.
    pat=r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    def hn(m): return m.group(1)+m.group(2)
    sub(D+'HackerNewsDemo/HackerNewsDemo.swift', pat, hn)
    def tel(m):
        a,b=m.group(1),m.group(2)
        if which=='views': a,b=b,a
        if 'batchLogProcessor' in a:
            return ("    let exportLogProcessor = TimelineLogRecordProcessor(\n"
                    "      nextProcessor: BatchLogRecordProcessor(logRecordExporter: logExporter)\n"
                    "    )\n"
                    "    let vitalsLogProcessor = ScopeSkippingLogRecordProcessor(\n"
                    "      VitalsLogRecordProcessor(nextProcessor: exportLogProcessor),\n"
                    "      skipping: scopesAboutThePast,\n"
                    "      nextProcessor: exportLogProcessor\n")
        if 'ScreenStackLogRecordProcessor' in a:
            return a
        raise SystemExit('unexpected Telemetry.swift conflict:\n'+a+'\n---\n'+b)
    sub(D+'HackerNewsDemo/Telemetry.swift', pat, tel)
elif which=='taps':
    pat=r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub('Package.swift', pat, lambda m: m.group(1)+m.group(2))
elif which=='applaunch':
    pat=r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub('Sources/Instrumentation/AppLaunch/Core/PlatformLifecycle.swift', pat, lambda m: m.group(1)+m.group(2))
elif which=='hangs':
    pat=r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub(D+'HackerNewsDemo/Telemetry.swift', pat, lambda m: m.group(2)+m.group(1))
    sub(D+'HackerNewsDemo/IntegrationTestScenario.swift', pat, lambda m: m.group(1)+m.group(2))
    sub('Tests/IntegrationTests/Assertions/CustomTelemetryTests.swift', pat, lambda m: m.group(1)+m.group(2))
    sub(D+'HackerNewsDemo/SettingsView.swift', pat, lambda m: '')
    p=D+'HackerNewsDemo/SettingsView.swift'; s=open(p).read()
    s=s.replace('private static let comingSoon: Set<String> = [\n  ]','private static let comingSoon: Set<String> = []'); open(p,'w').write(s)
    def pbx(m):
        a,b=m.group(1),m.group(2)
        if 'runOnlyForDeploymentPostprocessing' in a:
            first,rest=a.split('\n',1); return first+'\n'+b+rest
        if 'XCSwiftPackageProductDependency' in a:
            return a+'\t\t};\n'+b
        return a+b
    sub(D+'HackerNewsDemo.xcodeproj/project.pbxproj', pat, pbx)
elif which=='replay':
    pat=r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub('Package.swift', pat, lambda m: m.group(1)+m.group(2))
    def hn(m):
        a,b=m.group(1),m.group(2)
        assert 'timelineController' in a and 'replayLabNavController' in b, b
        nav=b.split('\n\n')[0].replace('tag: 2)', 'tag: 3)')
        a=a.replace('[homeNavController, timelineController, settingsNavController]',
                    '[homeNavController, timelineController, settingsNavController, replayLabNavController]')
        return nav+'\n\n'+a
    sub(D+'HackerNewsDemo/HackerNewsDemo.swift', pat, hn)
    def tel(m):
        a,b=m.group(1),m.group(2)
        if a.startswith('import '): return a+b
        if a.strip()=='@MainActor': return b+a
        if 'ScreenStackLogRecordProcessor' in a: return a
        if 'AppHangInstrumentation.install' in a:
            return b.replace('    // TODO: no app hang instrumentation\n','')+a
        raise SystemExit('unexpected Telemetry.swift conflict:\n'+a+'\n---\n'+b)
    sub(D+'HackerNewsDemo/Telemetry.swift', pat, tel)
    p=D+'HackerNewsDemo/Telemetry.swift'; s=open(p).read()
    old='      VitalsLogRecordProcessor(nextProcessor: exportLogProcessor),\n      skipping: scopesAboutThePast,'
    assert s.count(old)==1; open(p,'w').write(s.replace(old,'      VitalsLogRecordProcessor(nextProcessor: exportLogProcessor),\n      skipping: scopesWithoutVitals,'))
    def pbx(m):
        a,b=m.group(1),m.group(2)
        if 'XCSwiftPackageProductDependency' in a:
            return a+'\t\t};\n'+b
        return a+b
    sub(D+'HackerNewsDemo.xcodeproj/project.pbxproj', pat, pbx)
    # git's clean merge lands the replay settings between the HTTP convention's comment and its property.
    p=D+'HackerNewsDemo/Telemetry.swift'; s=open(p).read()
    c='  // The demo itself keeps the instrumentation default; integration launches\n  // choose it with `--httpSemanticConvention`.\n'
    v='  static var httpSemanticConvention: HTTPSemanticConvention {'
    if c+'  /// Session replay settings' in s:
        s=s.replace(c,'',1).replace(v,c+v,1); open(p,'w').write(s)
elif which=='jitter':
    pat=r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub('Tests/IntegrationTests/Assertions/HangTests.swift', pat, lambda m: m.group(1)+'\n'+m.group(2))
elif which=='coreml':
    pat=r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    def both(m):
        a,b=m.group(1),m.group(2)
        if a.startswith('          name:'):
            # Both items add a target before the same one; the shared tail closes only the second.
            return a+'          exclude: ["README.md"]\n        ),\n        .target(\n'+b
        return a+b
    sub('Package.swift', pat, both)
elif which=='defaultview':
    pat=r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    # Both items append a test to MeterProviderTests; the shared tail closes only the second.
    sub('Tests/OpenTelemetrySdkTests/Metrics/MeterSdkTests.swift', pat, lambda m: m.group(1)+'  }\n\n'+m.group(2))
elif which=='dyld':
    pat=r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n'
    sub('Sources/Instrumentation/AppLaunch/Mincore/MincoreAppStartRecorder.swift', pat, lambda m: m.group(1)+'\n'+m.group(2))
elif which=='mainthread':
    # memory-vm and main-thread both extend the generated Device enum: memory-vm's cases and its
    # value structs, main-thread's cases. Weaver emits every case in name order, then the structs,
    # so main-thread's cases go between the two. Both sides start inside the shared `/**` line.
    p='Sources/Instrumentation/SemanticConventions/Attributes/Device_attributes.swift'
    s=open(p).read(); head=s[:s.index('<<<<<<< ')]; doc=head[head.rstrip('\n').rfind('\n')+1:]
    def device(m):
        a,b=m.group(1),m.group(2)
        k=a.rfind('\n\n',0,a.index('    public struct'))+2
        return a[:k]+doc+b+'\n'+a[k:]
    sub(p, r'<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n', device)
elif which=='activity':
    root='Sources/Instrumentation/SemanticConventions/'
    sub(root+'model/swift/registry.yaml',
        r'<<<<<<< ours\n(      - id: app\.start\.dyld\.embedded_images\n.*?)=======\n(  - id: registry\.swift\.device_activity\n.*?)>>>>>>> theirs\n',
        lambda m: m.group(1)+m.group(2))
    p=root+'Attributes/Device_attributes.swift'
    members={}
    header=None
    footer='\n  }\n}'
    for stage in (2,3):
        side=subprocess.check_output(['git','show',f':{stage}:{p}'],text=True)
        prefix,*blocks=re.split(r'\n\n(?=    /\*\*)',side.removesuffix(footer))
        if not side.endswith(footer) or not blocks or header not in (None,prefix):
            sys.exit('unexpected Device enum layout')
        header=prefix
        for block in blocks:
            key=re.search(r'^    (case|public struct) (\w+)',block,re.M).groups()
            if members.setdefault(key,block)!=block:
                sys.exit(f'conflicting Device definitions for {key[1]}')
    open(p,'w').write('\n\n'.join([header]+[members[k] for k in sorted(members)])+footer)

NOTES = {
    "activity": "Conflict resolution: retained the dyld attribute before the device\nregistry groups and merged the generated Device cases and value structs\nin Weaver order.",
    "timeline": "Conflict resolution: kept both floating bars (screen stack and telemetry)\nin SceneDelegate, and chained the screen, vitals and timeline log\nprocessors in Telemetry.swift so feat(screen) and the timeline both see\nevery record.",
    "views": "Conflict resolution: kept both floating bars (telemetry and screen\nstack) in SceneDelegate, and chained the screen, vitals and timeline log\nprocessors in Telemetry.swift so feat(screen) and upstream's timeline\nboth see every record.",
    "taps": "Conflict resolution: kept the AppHang and InteractionInstrumentation\nproducts side by side in Package.swift.",
    "applaunch": "Conflict resolution: PlatformLifecycle.swift imports both\nInstrumentationCommon, for feat(screen)'s shared first-frame reader, and\nOpenTelemetryApi.",
    "hangs": "Conflict resolution: kept both the screen-navigation and the hang, anr\nand anr-report integration scenarios; linked AppHang beside SwiftProtobuf\nin the demo project; imported both AppHang and Combine in Telemetry.swift;\nand emptied the demo's coming-soon list, since vitals made CPU and Memory\nTest live upstream and this commit makes Trigger App Hang live.",
    "replay": "Conflict resolution: kept ScreenInstrumentation and SessionReplay side by\nside in Package.swift, the demo project and Telemetry.swift. The replay\nlab is a fourth tab after Telemetry and Settings. Replay starts before\nAppHang installs. The Vitals log processor skips the replay scope\nthrough the chain the screen and timeline processors already use.",
    "coreml": "Conflict resolution: kept the AudioSessionInstrumentation and\nCoreMLInstrumentation products and targets side by side in Package.swift.",
    "defaultview": "Conflict resolution: kept memory-vm's observable-long test and this\nitem's default-aggregation test side by side in MeterSdkTests.swift.",
    "dyld": "Conflict resolution: kept the launch histograms' bucket advice and the\nembedded_images attribute name side by side in MincoreAppStartRecorder.",
    "mainthread": "Conflict resolution: Device_attributes.swift keeps memory-vm's and this\nitem's attributes, with every case in name order and then memory-vm's\nvalue structs, as the semantic conventions generator emits them.",
    "jitter": "Merged dev/apphang-jitter into feat/hangs first, keeping both the\\nframework-only hang filter and the jitter assertions in HangTests.swift.",
}
print(NOTES[which])
