package buzz.linkx.screen;

import com.android.build.api.instrumentation.AsmClassVisitorFactory;
import com.android.build.api.instrumentation.ClassContext;
import com.android.build.api.instrumentation.ClassData;
import com.android.build.api.instrumentation.InstrumentationParameters;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Tencent's ScreenCaptureService posts a foreground notification with no
 * small icon. startForeground rejects it, and the SDK swallows that failure,
 * so Android 14+ kills the process during screen share.
 */
public abstract class ScreenCaptureIconFactory
    implements AsmClassVisitorFactory<InstrumentationParameters.None> {

    @Override
    public ClassVisitor createClassVisitor(ClassContext classContext, ClassVisitor next) {
        return new ClassVisitor(Opcodes.ASM9, next) {
            @Override
            public MethodVisitor visitMethod(
                int access,
                String name,
                String descriptor,
                String signature,
                String[] exceptions
            ) {
                MethodVisitor visitor = super.visitMethod(access, name, descriptor, signature, exceptions);
                if ("createNotification".equals(name)
                    && "()Landroid/app/Notification;".equals(descriptor)) {
                    return new AddSmallIcon(visitor);
                }
                return visitor;
            }
        };
    }

    @Override
    public boolean isInstrumentable(ClassData classData) {
        return "com.tencent.rtmp.video.ScreenCaptureService".equals(classData.getClassName());
    }

    static final class AddSmallIcon extends MethodVisitor {
        /** android.R.drawable.ic_dialog_info. Stable framework id, no app R. */
        private static final int ICON = 17301659;

        AddSmallIcon(MethodVisitor visitor) {
            super(Opcodes.ASM9, visitor);
        }

        @Override
        public void visitMethodInsn(
            int opcode,
            String owner,
            String name,
            String descriptor,
            boolean isInterface
        ) {
            if (opcode == Opcodes.INVOKEVIRTUAL
                && "android/app/Notification$Builder".equals(owner)
                && "build".equals(name)) {
                super.visitInsn(Opcodes.DUP);
                super.visitLdcInsn(ICON);
                super.visitMethodInsn(
                    Opcodes.INVOKEVIRTUAL,
                    "android/app/Notification$Builder",
                    "setSmallIcon",
                    "(I)Landroid/app/Notification$Builder;",
                    false
                );
                super.visitInsn(Opcodes.POP);
            }
            super.visitMethodInsn(opcode, owner, name, descriptor, isInterface);
        }
    }
}
