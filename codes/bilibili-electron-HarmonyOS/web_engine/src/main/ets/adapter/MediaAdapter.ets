// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { injectable, inject } from 'inversify';
import { BusinessError } from '@ohos.base';
import image from '@ohos.multimedia.image';
import { Size } from '@kit.ArkUI';
import { AbilityManager } from '../common/AbilityManager';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import LogMethod from '../common/LogDecorator';
import { camera } from '@kit.CameraKit';

const TAG: string = 'media';

@injectable()
export class MediaAdapter extends BaseAdapter {
  private previewReceiver: image.ImageReceiver;
  private defaultSize: Size = {
    width: 320,
    height: 240
  };
  private abilityManager: AbilityManager;

  constructor(
    @inject(AbilityManager) abilityManager: AbilityManager) {
    super();
    this.previewReceiver =
      image.createImageReceiver(this.defaultSize, image.ImageFormat.JPEG, 8);
    this.abilityManager = abilityManager;
  }

  @LogMethod
  getPreviewSurfaceId(callback?: Function) {
    this.previewReceiver.getReceivingSurfaceId().then((id:string) => {
      callback && callback(id);
    }).catch((err: BusinessError) => {
      LogUtil.error(TAG, `Failed to get Preview Surface:` + JSON.stringify(err));
      // fix(m15-d): 原失败分支不调 callback,JS 侧等待 surface id 的 Promise 永久挂起。
      callback && callback('');
    });
  }

  @LogMethod
  getImageReceiver() {
    // fix(m13-media): 原每次调用都注册一个新监听且从不 off,重复调用会导致
    // 每张图片触发 N 次回调。先注销旧监听再注册。
    try {
      this.previewReceiver.off('imageArrival');
    } catch (err) {
      LogUtil.warn(TAG, 'off imageArrival before re-register: ' + JSON.stringify(err));
    }
    this.previewReceiver.on('imageArrival', () => {
      let img: image.Image = this.nativeContext.readImageFromReceiver(this.previewReceiver);
      if (img) {
        img.release();
      } else {
        LogUtil.error(TAG, 'image undefined');
      }
    })
  }
  
  getCameraOrientation(): number {
    let context = getContext(this);
    let cameraManager = camera.getCameraManager(context);
    let cameraDevices = cameraManager.getSupportedCameras();
    if (cameraDevices.length) {
      return cameraDevices[0].cameraOrientation;
    }
    LogUtil.error(TAG, 'cameraDevices is null, get cameraDevices failed');
    return 0;
  }

  @LogMethod
  beep() {
    LogUtil.info(TAG, 'Beep is called');
  }
}
