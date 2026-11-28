// Copyright (c) 2024 Huawei Device Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import { injectable } from 'inversify';
import { BaseAdapter } from '../common/BaseAdapter';
import LogUtil from '../utils/LogUtil';
import { BusinessError } from '@ohos.base';
import image from '@ohos.multimedia.image';
import { faceDetector, textRecognition } from '@kit.CoreVisionKit';
import LogMethod from '../common/LogDecorator';

const tag: string = 'ShapeDetection';

interface PixelPoint {
  x: number;
  y: number;
}

interface TextLine {
  topLeft: PixelPoint;
  topRight: PixelPoint;
  bottomRight: PixelPoint;
  bottomLeft: PixelPoint;
  value: string;
}

interface Face {
  leftEye: PixelPoint;
  rightEye: PixelPoint;
  nose: PixelPoint;
  mouth: PixelPoint;
  x: number;
  y: number;
  width: number;
  height: number;
}

@injectable()
export class ShapeDetectionAdapter extends BaseAdapter {
  @LogMethod
  TextDetect(buffer: ArrayBuffer, width: number, height: number, callback: Function): void {
    let textlines: Array<TextLine> = [];
    let opts: image.InitializationOptions = { editable: true, pixelFormat: image.PixelMapFormat.RGBA_8888, size: { height: height, width: width } };
    image.createPixelMap(buffer, opts, (error: BusinessError, pixelMap: image.PixelMap) => {
      if (error) {
        LogUtil.error(tag, `createPixelMap failed, caused by:${JSON.stringify(error)}`);
        callback([], 0);
        return;
      }
      const visionInfo: textRecognition.VisionInfo = {
        pixelMap: pixelMap
      };
      textRecognition.recognizeText(visionInfo,
        (error: BusinessError, data: textRecognition.TextRecognitionResult) => {
          // fix(m15-e): 原不检查 error,出错时 data.blocks 为 undefined 直接崩溃。
          if (error) {
            LogUtil.error(tag, `recognizeText failed: ${JSON.stringify(error)}`);
            callback([], 0);
            return;
          }
          for (let i = 0; i < data.blocks.length; i++) {
            for (let j = 0; j < data.blocks[i].lines.length; j++) {
              const cornerpoints = data.blocks[i].lines[j].cornerPoints;
              const line: TextLine = {
                topLeft: { x: cornerpoints[0].x, y: cornerpoints[0].y },
                topRight: { x: cornerpoints[1].x, y: cornerpoints[1].y },
                bottomRight: { x: cornerpoints[2].x, y: cornerpoints[2].y },
                bottomLeft: { x: cornerpoints[3].x, y: cornerpoints[3].y },
                value: data.blocks[i].lines[j].value
              }
              textlines.push(line);
            }
          }
          callback(textlines, textlines.length);
        });
    })
  }

  @LogMethod
  FaceDetect(buffer: ArrayBuffer, width: number, height: number, callback: Function): void {
    let opts: image.InitializationOptions =
      { editable: true, pixelFormat: image.PixelMapFormat.RGBA_8888, size: { height: height, width: width } };
    image.createPixelMap(buffer, opts, async (error: BusinessError, pixelMap: image.PixelMap) => {
      if (error) {
        LogUtil.error(tag, `createPixelMap failed, caused by:${JSON.stringify(error)}`);
        callback([], 0);
        return;
      }
      let visionInfo: faceDetector.VisionInfo = {
        pixelMap: pixelMap
      };
      // fix(m15-e): 原无 try/catch,detect rejection 成为未处理异常且 callback 永不触发。
      let data: faceDetector.Face[] = [];
      try {
        data = await faceDetector.detect(visionInfo);
      } catch (err) {
        LogUtil.error(tag, `faceDetector.detect failed: ${JSON.stringify(err)}`);
        callback([], 0);
        return;
      }
      if (data.length === 0) {
        LogUtil.error(tag, "No face is detected in the image.");
        callback([], 0);
        return;
      }
      const faces = data.map(face => {
        const vertexs = face.points;
        const faceVertex: Face = {
          leftEye: { x: vertexs[0].x, y: vertexs[0].y },
          rightEye: { x: vertexs[1].x, y: vertexs[1].y },
          nose: { x: vertexs[2].x, y: vertexs[2].y },
          //The mouth is calculated as the left lip plus the right lip divided by two
          mouth: { x: (vertexs[3].x + vertexs[4].x) / 2, y: (vertexs[3].y + vertexs[4].y) / 2 },
          x: face.rect.left,
          y: face.rect.top,
          width: face.rect.width,
          height: face.rect.height
        };
        return faceVertex;
      });
      callback(faces, faces.length);
    })
  }
}